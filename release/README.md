# Air-gapped Coder workspace release

Run from this copied release directory. The host needs Bash, Just,
direnv, Zarf 0.83 or later, kubectl, base64, and sha256sum. A full release
contains `coder-workspaces-artifacts` for image mirroring and
`coder-workspaces-publish` for template publication. A publication-only release
requires its pinned images to be present in the registry already.

## Platform prerequisites

The consuming platform provides Coder Community, the namespaces, registry,
Git access, any platform CA, and the control plane's offline provider mirror.
Credential ownership is fixed:

| Namespace | Secret | Owner |
| --- | --- | --- |
| `coder-template-publisher` | `zot-reader` | Platform: publisher and modules image pull access |
| `coder-template-publisher` | `coder-template-publisher-auth` | Package: supplied Coder API token |
| Workspace namespace (`coder` by default) | `private-registry` | Platform: workspace and image-volume pull access |

The Coder token cannot replace registry credentials. The publisher mounts the
modules image recorded in `RELEASE-METADATA` read-only at `/opt/coder-modules`
and bundles its sources into the templates. New template revisions need no
control-plane modules mount.

The cluster needs amd64 nodes, Kubernetes and a compatible CRI supporting
`spec.volumes[].image`, any required `ImageVolume` gate, and executable
code-server image mounts. Provide a default StorageClass or set
`HOME_STORAGE_CLASS`; growing existing home disks requires volume expansion.
The built-in provisioner needs namespace-scoped workspace resource permissions,
including `create`, `get`, `patch`, and `delete` on agent-token Secrets, plus
the pinned Kubernetes provider's cluster-scoped, list-only CRD discovery.
Workspace Pods need no Kubernetes API permissions to consume their Secrets.

The publisher policy allows DNS through kube-system Pods labeled
`k8s-app=kube-dns` and Coder through TCP 8080 on Pods labeled
`app.kubernetes.io/name=coder` and `app.kubernetes.io/instance=coder` in namespace
`coder`. Preserve that contract or adapt the policy alongside the platform.
The platform also owns workspace network policies and a CNI that enforces them.

## Configure

```sh
sha256sum --check SHA256SUMS
cp .env.example .env
$EDITOR .env
direnv allow
```

Keep host kubeconfig, CA, and cache settings in `.env`. Set `SSL_CERT_FILE` to
the platform CA file; Zarf's TLS implementation reads it directly. `.envrc`
loads `.env`, resolves relative host paths from the copied release directory,
and creates the cache directories. Just uses the resulting environment.

The shipped `zarf-config.yaml` contains the non-secret deployment inputs.
Zarf reads `init.registry.url` and `init.registry.push_username` directly when
mirroring; these settings do not require `zarf init`. A YAML anchor shares the
registry URL with `package.deploy.set.REGISTRY`. Publication inputs and the
project image digests filled in during packaging remain under `package.deploy.set`.

The recipe reads the writer password from Herd Zero's fixed
`Secret/flux-system/zot-writer`, key `password`, and passes it only in Zarf's
environment.

Verify checksums before editing the config. To move the release to another
registry, edit the hostname at `REGISTRY: &registry`. Both mirroring and
publication use it. Project image overrides take `path@sha256:<digest>` within
that registry. When carrying an override forward from an older release, remove
its hostname and any tag before `@`. An empty image disables its project.
Never put registry passwords or a Coder API token in either
configuration file. For an existing `.env`, rename `REGISTRY_CA_FILE` to
`SSL_CERT_FILE` if needed. If both releases were copied to the same transport
directory, use the CA path from the shipped `.env.example`. You can remove
the other legacy registry settings.

## Deploy

Create a short-lived API token manually in Coder with Template Admin or Owner
rights, then run with direnv's shell hook enabled:

```sh
just deploy
```

Without a shell hook, run `direnv exec . just deploy` after `direnv allow`.
Use the same `direnv exec .` prefix for `just mirror` and `just publish`.

`just deploy` mirrors this release's images and then publishes its templates.
A failed mirror stops publication. Publication prompts for the token with input
hidden. The prompt runs in Bash inside the recipe, so the command also works
from Zsh. Revoke the API token in Coder immediately after the attempt, whether
deployment succeeds or fails.

For publication-only media whose images, including `CODER_MODULES_IMAGE`, are
already mirrored, use `just publish` instead; it prompts in the same way.
`just mirror` mirrors images independently. The images package is mirror-only;
never deploy it.

The recipes select the exact package names fixed during packaging, including
the image package's `registry` or `local` flavor suffix, and print the release
identity before running Zarf. They explicitly set `ZARF_CONFIG` to
this directory's `zarf-config.yaml`, overriding any inherited config path.
Keep the generated Justfile, packages, and config from the same release together.

For noninteractive use, supply `ZARF_VAR_CODER_TOKEN` in the environment to skip
the prompt. `just publish` forwards the token through `--set-variables`.
The package declares `CODER_TOKEN` as sensitive without a format regex.
The recipe and publisher reject empty values; Coder validates the
token. Zarf reads the other inputs from the release's `zarf-config.yaml`.

The package applies `coder-template-publisher-auth` as a regular Secret and
waits for the Job to complete. The Secret and its rendered value remain in the
cluster and Helm release history; `sensitive` suppresses logging, not storage.
Revoke the token in Coder after every attempt. Publisher logs are available with
`kubectl -n coder-template-publisher logs -f job/template-publisher`.
`zot-reader` remains platform-owned and is never created from the Coder token.

If publication fails because the legacy `coder-template-publisher-auth` Secret
lacks Helm ownership metadata, delete that Secret once, then retry `just publish`
with a fresh token. The package recreates it under Helm ownership; later
publications update it normally. This is a one-time migration, not a deploy step:

```sh
kubectl -n coder-template-publisher delete secret coder-template-publisher-auth
```

Run one publication at a time. Each deployment replaces the previous Job, applies
the ConfigMaps, updates the Secret with the supplied token, and waits for the new
Job to complete. The publisher verifies directly in Coder that both expected
content-hashed template versions are successful and active. A failure prints
publisher status and recent logs. Retry an interrupted deployment with a fresh
token; unchanged template content and variables reuse the same version.
Publishing an older release reactivates its template versions; existing
workspaces retain their versions until explicitly updated.

After successful publication, an administrator updates selected workspaces to
the new template version in the Coder UI. Restarting a workspace alone does not
select the new version.

Retain a legacy control-plane modules mount while older template revisions still
reference `/opt/coder-modules/...`. Remove it only after migrating workspaces and
retiring those revisions; newly bundled revisions do not use that mount.
