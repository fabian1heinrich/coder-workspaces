# Workspaces

This directory owns two Coder templates for disconnected Kubernetes:

- `python-workspace` offers a sandbox with selectable images and managed
  Python 3.13 project images with a local Jupyter kernel.
- `k8s-dev` is a language-neutral operations environment for working with a
  Kubernetes cluster through `kubectl`, Kustomize, and Helm.

## Runtime behavior

Both templates carry their upstream module sources under `./modules/` in the
published archive. Each revision retains its own sources independently of later
module image releases. Both create their Kubernetes resources and persistent
home through the shared
[`kubernetes-workspace`](../modules/kubernetes-workspace/README.md) module in
the Coder template archive, which also derives their names and labels from the
workspace identity. They persist `/home/coder`, request and limit CPU and
memory, limit ephemeral storage, and run as UID/GID 1000 with the restricted
pod defaults identically.
Both templates set the **Dark 2026** theme and disable Copilot Chat in
code-server's User settings at workspace startup.
code-server is mounted read-only at `/opt/code-server`. Each template mounts
its independently versioned approved VSIX set at `/opt/vsix`. The Kubernetes
template gets checksum-locked `kubectl` and Helm clients from its dedicated
workspace image. Startup never contacts package managers, extension
marketplaces, or public artifact registries.

Platform startup ships with the mounted tooling, so templates do not depend on
the workspace base image. Before the Coder agent starts, the shared Pod module
runs `/opt/code-server/libexec/sync-extensions` from the code-server payload,
then any image-specific `startup_commands`; the Python template uses this to
sync managed projects' locked dependencies. The module passes the VSIX image
digest as `CODER_VSIX_IMAGE_DIGEST`. The VSIX payload holds the approved set
already installed by the pinned code-server at image build, so a changed digest
replaces the installed set with a plain copy from `/opt/vsix` instead of
installing each extension. An empty payload clears the set, while a missing
mount or a payload of `.vsix` archives fails startup.
An unchanged digest leaves the installed directory untouched, including user
changes. This manages the supplied baseline rather than enforcing installed
contents continuously. Publish the matching template and rebuilt code-server
payload together when changing this startup contract.

A workspace image must be linux/amd64 with glibc (the mounted code-server build
is not musl-compatible), provide `/bin/sh` plus `curl` or `wget` for Coder's
agent download, and run as UID/GID 1000. The module sets `HOME=/home/coder` on
the persistent volume; the login shell, account name, and tools stay
image-owned. A passwd entry for UID 1000 is recommended for Git and SSH.
Templates that keep the default read-only root filesystem also need an image
that writes only to `/home/coder` and `/tmp`.

Repository authentication is deployment-owned. `git_auth_mode` explicitly
selects `anonymous`, `secret`, or `external-auth`. Secret mode consumes a
generic Kubernetes Secret with `username` and `password` keys through the
shared kubernetes-workspace module; external-auth uses a configured Coder provider.
The shared module supplies Secret credentials through Git's runtime
credential-helper configuration, while the workspace image, startup commands,
and persistent home remain independent of that choice.

See the [Python workspace](python/README.md) and [Kubernetes
workspace](k8s-dev/README.md) documentation for template-specific behavior.

The `k8s-dev` environment mounts no ServiceAccount token. Users supply
`~/.kube/config` in their persistent home directory.

Agent credentials live in a per-workspace Secret referenced by the Pod's
environment. Stopping the workspace removes that Secret along with the
Deployment. Updating an older workspace to this template replaces its Pod and
removes obsolete ReplicaSets after the rollout completes; retained template
versions and Coder-managed OpenTofu state still require privileged access.

## Cluster requirements

- amd64 nodes and Coder Community 2.36.0 with the provider versions pinned in
  the control-plane Containerfiles.
- The built-in provisioner identity needs the namespace-scoped workspace
  resource permissions, including `create`, `get`, `patch`, and `delete` on
  Secrets for agent credentials, and the pinned Kubernetes provider's
  cluster-scoped, list-only CRD discovery permission. See the local
  [Role exception](../dev/crd-discovery-rbac.yaml); it grants no custom resource
  access or cluster-wide workspace management.
- The publisher must be able to pull the package's pinned modules image from
  the internal registry and mount it read-only at `/opt/coder-modules`.
  Publication bundles upstream sources and `kubernetes-workspace` into each template
  archive; the built-in provisioner uses that archive and its offline provider
  mirror. See [module distribution and migration](../modules/README.md).
- Kubernetes and a compatible CRI supporting `spec.volumes[].image`. Image
  volumes are [stable and enabled by default in Kubernetes
  1.36](https://kubernetes.io/docs/tasks/configure-pod-container/image-volumes/).
  Earlier releases that expose the feature may require the `ImageVolume` gate.
- The code-server image-volume mount must permit execution; some runtimes mount
  image volumes `noexec`.
- Digest-pinned workspace, code-server, and VSIX references that the cluster
  can resolve from its internal registry. If an image-rewriting agent is used,
  it must rewrite both `spec.containers[].image` and
  `spec.volumes[].image.reference` on dynamically provisioned Pods.
- A default StorageClass or an explicit `home_storage_class`, plus a CNI that
  enforces the platform egress policy. The StorageClass must support volume
  expansion to grow an existing home disk.

The [local cluster profile](../dev/README.md) pins the node image used by the
kind helper. Before accepting another cluster/runtime combination, confirm image
volumes pull through the internal registry, `/opt/code-server/bin/code-server`
executes from its read-only mount, home storage survives Pod replacement, and
the CNI enforces the intended traffic rules.

The consuming platform owns workspace network policy: allow DNS, the Coder API
and relay, configured Git, and explicitly required internal services. `k8s-dev`
adds `com.coder.network-api=true` for policies allowing approved Kubernetes API
endpoints; the label itself grants no RBAC permissions. The local package denies
ordinary Pod ingress and uses Coder's relay. Platforms enabling direct agent
connections must also allow that traffic. Kubernetes node-traffic exceptions
mean NetworkPolicy alone cannot isolate credentials or the hosting API.

## Build and release

`just package-dev-local` builds images and packages the local platform.
`just package-production-local` packages local images for an existing production
platform; `just package-production-registry` uses the published pins. See the
root [workflow](../README.md).

Image provenance and upgrade steps live in each workspace's Containerfiles,
locks, and README.

Published workspace images have mutable SemVer aliases and `sha-<commit>`
traceability tags. The release manifest records the build tag with its digest.
Workspace Pods pull `<registry>/<path>@sha256:<digest>`. Retain old digests
while any template revision, release, package, or workspace uses them.
