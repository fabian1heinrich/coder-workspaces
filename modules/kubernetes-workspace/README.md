# kubernetes-workspace

Repository-owned OpenTofu module for the Kubernetes side of a Coder workspace:
its Deployment, agent-token Secret, and persistent home claim. The publisher
copies this directory into every template archive, consumed through
`./kubernetes-workspace`. This directory remains the single source of truth for
the workload identity, pod security contract, read-only OCI image volumes, and
persistence boundary. Workspace Pods never automount a Kubernetes
ServiceAccount token; cluster credentials belong in user-managed persistent
state.

The module reads the workspace and its owner from the Coder provider and
derives resource names, labels, the owner annotation, and the started/stopped
lifecycle itself. The Deployment selector carries only the stable workspace ID,
so renaming a workspace or its owner never invalidates an existing Deployment.
Templates can add labels through `extra_labels`, but cannot replace identity or
selector labels. The module also attaches the home claim's Coder metadata and
exposes its ephemeral storage settings for the agent's metadata.

`CODER_AGENT_TOKEN` uses a Secret reference, so Pod and Deployment readers do
not receive the token value. The Secret follows the started/stopped lifecycle;
its resource version triggers Pod replacement when the token changes. Old
ReplicaSets are not retained after a successful rollout. The built-in provisioner
needs namespace-scoped `create`, `get`, `patch`, and `delete` on Secrets.
Secret contents remain in Coder-managed OpenTofu state; Secret readers and users
with Pod execution or workload creation access still have credential access.

The module makes no assumptions about the workspace base image beyond the
[workspace image contract](../../workspaces/README.md#runtime-behavior): it
sets `HOME=/home/coder` on the persistent volume and leaves the login shell,
account name, and tools to the image. Before the agent starts it runs
`/opt/code-server/libexec/sync-extensions` from the mounted code-server payload
and passes the selected VSIX image digest as `CODER_VSIX_IMAGE_DIGEST` for that
reconciliation. Digest changes rebuild the installed set, including an empty
set; unchanged digests preserve user state.

`git_auth_mode=secret` adds URL-scoped Git configuration and reads `username`
and `password` from the named Kubernetes Secret. Git's inline credential
helper reads those runtime environment variables, so the module neither
assumes a Git implementation nor persists credentials in the home directory.
`anonymous` and `external-auth` add no Git credential environment variables.

Templates keep what is genuinely template-specific: parameters, the agent and
its modules, workspace metadata, sizing, and any optional `startup_commands`
their runtime image provides.

Upstream Coder modules are copied from the publisher's read-only modules image
into `./modules/` in the same template archive; see
[`modules/README.md`](../README.md).

## Kubernetes provider upgrades

The Deployment uses `kubernetes_manifest` only because the pinned
`hashicorp/kubernetes` provider has no `image` volume source in its typed
resources. That resource reads cluster schemas while planning, which is why the
built-in provisioner needs the cluster-scoped, list-only CRD discovery
[Role exception](../../dev/crd-discovery-rbac.yaml). As of provider 3.6.0
(November 2026) the typed pod volume schema still lacks it.

When upgrading the provider pin in `coder.Containerfile` and every
`versions.tf`, check the release's pod volume schema for an `image` block with
`reference` and `pull_policy`. Once it exists, switch the Deployment to
`kubernetes_deployment_v1`, remove the CRD discovery Role exception from every
package, and drop its entry from the cluster requirements in
[`workspaces/README.md`](../../workspaces/README.md).
