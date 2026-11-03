# Production release

Production needs two packages: `coder-workspaces-artifacts` mirrors images into
an existing registry; `coder-workspaces-publish` publishes both templates into
an existing Coder Community deployment. Only the latter is deployed, with
`--connected` so Zarf preserves the internal image references.

| Path               | Responsibility                                     |
| ------------------ | -------------------------------------------------- |
| `zarf.yaml`        | Template publication package                       |
| `images/zarf.yaml` | Mirror package with `registry` and `local` flavors |
| `publisher/`       | Production publisher overlay                       |
| `deploy/`          | Deployment files copied into each release bundle   |

`zarf.yaml` is the publication entry point. The image package selects published,
digest-pinned images with `--flavor registry` or locally built OCI archives with
`--flavor local`. Both flavors produce `coder-workspaces-artifacts`.
Deployment inputs use Zarf's native `zarf-config.yaml`.

Both flavors group images into workspace runtimes, Coder modules, workspace
tooling, project images, and the publisher runtime. `dev/zarf.yaml` imports the
same components from `images/zarf.yaml` with `--flavor local`, keeping the archive
list in one place. Imports do not inherit package metadata, so development keeps
version `0.1.0` without supplying the production `RELEASE_ID`. The development
server image and Git repositories remain in `dev/`.

Publication imports the shared lifecycle from `template-publisher/zarf.yaml`
and supplies the production overlay. That definition is used only for imports
and omits its package version and environment inputs.

## Build

Choose one source, from a clean committed checkout:

| Command                            | Image source                                |
| ---------------------------------- | ------------------------------------------- |
| `just package-production-registry` | `registry` flavor with published image pins |
| `just package-production-local`    | `local` flavor with OCI archives built here |

They produce `$BUILD_DIR/releases/YYYY.MM.DD-g<12-character-sha>-registry` or
`$BUILD_DIR/releases/YYYY.MM.DD-g<12-character-sha>-local` with the two packages,
deployment instructions, `zarf-config.yaml`, `.env.example`, `RELEASE-METADATA`,
and `SHA256SUMS`. The package version comes from committed `HEAD`; the directory
suffix keeps builds from the two image sources separate. Packaging builds in a
temporary directory and replaces that source's local bundle only after success.
A failed build leaves the previous bundle intact.
Zarf appends `-registry` or `-local` to the image package filename; the copy and
deployment recipes select the matching flavor. The publication package has no flavor.

Build and copy the current commit's release to an existing transport directory:

```sh
just copy /path/to/media
just copy-all /path/to/media
just copy-all-local /path/to/media
```

Choose `copy` for the publication package and deployment files when the images
are already mirrored, or `copy-all` to include the image package too. These use
published image pins. Use `copy-all-local` to build local images and copy both
production packages with their deployment files. Every copy command rebuilds
its packages on every run; local image builds reuse cached layers where possible.
A failed build stops the copy. All require a clean committed checkout. They write
to `coder-workspaces/<release>-publish-registry`,
`coder-workspaces/<release>-all-registry`, or
`coder-workspaces/<release>-all-local` under the destination, overwrite matching
files, and regenerate checksums.
Repeated runs can reuse the same destination; shipped configuration files are
also overwritten. Omit the argument to use `RELEASE_DESTINATION` from the
environment or `.env` loaded by direnv; an explicit argument takes precedence.

Run the recipes as your normal user with write access to the transport directory.
Release directories on the media are `0755`; shipped files and local production
bundle files are `0644`, even with a restrictive Linux umask. Copying stages the
payload before replacing shipped files, including read-only files from a previous
run. Existing operator files such as `.env` and `kubeconfig` keep their permissions
and are excluded from generated checksums. The recipes do not change ownership
or permissions on the transport directory or its ancestors; those must already
allow the intended users access.

The `registry` flavor in `images/zarf.yaml` owns the production pins. Packaging
feeds those references into publication and fills the project images in
`zarf-config.yaml`.
Local builds use the same repository paths and their actual archive digests.
No registry push is required to build local production media.
Preserve old digests while any template revision, package, release, or workspace
references them.

For a registry-based release containing image changes:

1. Merge the image sources and wait for the successful `main` image workflow.
2. Copy the changed images' references from that run's Actions summary into the
   `registry` flavor in `images/zarf.yaml`, replacing only `ghcr.io` with the
   package's logical registry `registry.invalid`. Commit the pin changes; keep unchanged pins.
3. Build from that clean commit with `just package-production-registry`.

Source changes alone never update deployed images. Local production packaging
uses the checkout's image sources directly and needs no registry publication.
Templates receive their image references from the publisher. Image versions
remain independent; packaging does not bump them.

## Publish

Follow the [copied release instructions](deploy/README.md). The shipped
`just deploy` mirrors that release's images and then publishes its templates;
`just publish` handles publication-only media. Packaging binds both recipes to
the exact release package names. Both use the adjacent `zarf-config.yaml`
explicitly, including when the shell has an inherited `ZARF_CONFIG`.
The config supplies the deployment inputs. `just deploy` and `just publish`
prompt for your manually created Coder token with input hidden; their Bash
prompt also works when invoked from Zsh. For noninteractive use, supply
`ZARF_VAR_CODER_TOKEN` in the environment. The recipe forwards the token through
`--set-variables`. Keep the token out of config files and release media.

The package declares a sensitive `CODER_TOKEN` variable and applies it through
the `coder-template-publisher-auth` Secret. Each deployment deletes the previous
publisher Job, applies the ConfigMaps, and waits for the new Job to complete.
The publisher verifies directly in Coder that each expected content-hashed
template version is successful and active. Failure output includes the Job
status and recent publisher logs. There are no Secret cleanup hooks: the token
remains in the Secret and Helm release history.
Revoke the API token in Coder after every attempt, including failed deployments.

Publication remains stateless and idempotent: template files and published
variables determine the version. Publication never updates existing workspaces;
an administrator performs those updates in the Coder UI. A template-only release
can use the registry recipe and skip mirroring when all pinned images are already
present.

## Platform responsibilities

The consuming platform provides the namespaces, Coder service, Git access,
and any platform CA. The credential responsibilities are:

| Namespace                                | Secret                          | Owner                                             |
| ---------------------------------------- | ------------------------------- | ------------------------------------------------- |
| `coder-template-publisher`               | `zot-reader`                    | Platform: publisher and modules image pull access |
| `coder-template-publisher`               | `coder-template-publisher-auth` | Package: supplied Coder API token                 |
| Workspace namespace (`coder` by default) | `private-registry`              | Platform: workspace and image-volume pull access  |

The Coder token cannot replace either registry credential.

The publisher policy allows DNS through kube-system Pods labeled
`k8s-app=kube-dns` and Coder through TCP 8080 on Pods labeled
`app.kubernetes.io/name=coder` and `app.kubernetes.io/instance=coder` in namespace
`coder`. The platform must preserve that service contract or adapt the policy
alongside its Coder deployment. It also supplies workspace policies and the
built-in provisioner permissions, including the narrow CRD discovery exception,
described in the [workspace requirements](../workspaces/README.md#cluster-requirements).
Agent-token Secrets require namespace-scoped `create`, `get`, `patch`, and
`delete` for the built-in provisioner identity. Workspace Pods need no Kubernetes
API permissions to consume them.

Mirror the release's `CODER_MODULES_IMAGE` from `RELEASE-METADATA` before
publication. The package mounts it read-only at `/opt/coder-modules` in the
publisher Job, using `zot-reader`. The publisher bundles the referenced sources
under `./modules/` alongside `./workspace-pod`, hashes them, and uploads the
complete template archive. Coder's built-in provisioners use that stored snapshot
and their offline provider mirror; the platform need not mount new module images
on the control plane for template releases.

Keep any legacy control-plane modules mount while retained template revisions
still use absolute `/opt/coder-modules/...` sources. Update workspaces manually
and retire those revisions before removing it. New bundled revisions keep their
module sources when later module images are released.
