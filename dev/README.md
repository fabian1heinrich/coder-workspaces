# Development package

`zarf.yaml` packages the complete local platform and locally built OCI
images. `publisher/` configures the shared template publisher for development.
The package imports the `local` image components from
`release/images/zarf.yaml` and the publication lifecycle
from `template-publisher/zarf.yaml`; the server image, bootstrap, and
Git repositories stay in this package.
`just package-dev-local` selects `--flavor local`. The imported image package's
release version is not inherited; development stays at `0.1.0`.
Run from the repository root with direnv loaded.

```sh
just create-kind-cluster
zarf init --components git-server --confirm
just package-dev-local
zarf package deploy "$BUILD_DIR/zarf-package-coder-workspaces-dev-local-amd64-0.1.0-local.tar.zst" --confirm
```

Use kind 0.33.0 on an amd64 host. The helper uses [`kind.yaml`](kind.yaml),
pinning Kubernetes 1.36.4 and containerd 2.3.4 through the node image digest from
the [upstream release](https://github.com/kubernetes-sigs/kind/releases/tag/v0.33.0).
It uses IPv4, kind's default networking with NetworkPolicy support, and its
default local storage provisioner. For disconnected cluster creation, pre-seed
that exact node image in Podman from connected preparation or an internal mirror.
The cluster must meet the [workspace requirements](../workspaces/README.md#cluster-requirements),
including executable image-volume mounts; the profile is not a substitute for
confirming those capabilities on the deployment host.
The package includes Coder Community 2.36.0, PostgreSQL, two built-in
provisioners with an offline provider mirror, a read-only modules image in the
publisher, both workspace templates, and mirrored Git repositories. Runtime
image references use the digests of the local OCI archives. Development stays
at `0.1.0`.

Rebuild and redeploy the same package to iterate. Container caching reuses
unchanged layers, and publication reuses unchanged template versions. Publication
does not modify existing workspaces; an administrator updates them from the Coder
UI when they should move to a newly active template version.

The publisher bundles upstream module sources into each template archive.
The local Coder values no longer mount modules on the control plane. When
upgrading an existing cluster, retain its legacy mount until workspaces have
moved to bundled revisions and older absolute-path revisions are retired, or
recreate the disposable development cluster. See [module distribution](../modules/README.md).

The development bootstrap creates its own publisher credential. Production
uses the separate [manually supplied token workflow](../release/README.md).
The development publisher maps Zarf's `private-git-server` Secret into the
templates' generic Git interface. Workspaces live in `coder`; publication runs
in `coder-template-publisher` without Kubernetes API permissions.

Coder and workspace pods run non-root. The provisioner's namespace-scoped Role
includes `create`, `get`, `patch`, and `delete` on Secrets for workspace agent
credentials, which appear as Secret references in Pod specifications. A separate
cluster-scoped, list-only CRD discovery role supports the pinned Kubernetes
provider and grants no access to custom resource instances.
`k8s-dev` mounts no ServiceAccount token: users supply `~/.kube/config`.
The local platform is a proof of concept without HA, backups, or recovery.

Network policy allows DNS for all Coder namespace Pods, Coder and mirrored Git
for workspaces, and PostgreSQL for Coder. Only Coder and `k8s-dev` receive an
explicit API allowance. Deployment resolves the API's individual IPv4 addresses;
redeploy if they change. The profile assumes endpoint port 6443 and Service port
443. Additional clusters or internal services need explicit platform policies.
Workspaces accept no ordinary Pod ingress; connections use Coder's relay and the
local UI uses port-forwarding. Node-traffic exceptions still apply, so these
policies do not replace RBAC or credential isolation.

Existing `k8s-dev` workspaces must be manually moved to the newly published
template version to receive the `com.coder.network-api` label. Publication alone
does not update their Pods.
