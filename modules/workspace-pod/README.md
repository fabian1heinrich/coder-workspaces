# workspace-pod

Repository-owned OpenTofu module that creates a workspace's persistent home
claim, agent-token Secret, and Deployment. The publisher copies this directory
into every template archive, consumed through `./workspace-pod`.
This directory remains the single source of truth for the pod security
contract, read-only OCI image volumes, and persistence boundary. Workspace
Pods never automount a Kubernetes ServiceAccount token; cluster credentials
belong in user-managed persistent state.

`CODER_AGENT_TOKEN` uses a Secret reference, so Pod and Deployment readers do
not receive the token value. The Secret follows the started/stopped lifecycle;
its resource version triggers Pod replacement when the token changes. Old
ReplicaSets are not retained after a successful rollout. The built-in provisioner
needs namespace-scoped `create`, `get`, `patch`, and `delete` on Secrets.
Secret contents remain in Coder-managed OpenTofu state; Secret readers and users
with Pod execution or workload creation access still have credential access.

The module passes the selected VSIX image digest as `CODER_VSIX_IMAGE_DIGEST`
for startup reconciliation. Digest changes rebuild the installed set, including
an empty set; unchanged digests preserve user state.

`git_auth_mode=secret` adds URL-scoped Git configuration and reads `username`
and `password` from the named Kubernetes Secret. Git's inline credential
helper reads those runtime environment variables, so the module neither
assumes a Git implementation nor persists credentials in the home directory.
`anonymous` and `external-auth` add no Git credential environment variables.

Templates keep what is genuinely template-specific: parameters, the agent and
its modules, workspace metadata, and the `startup_commands` their runtime image
provides.

Upstream Coder modules are copied from the publisher's read-only modules image
into `./modules/` in the same template archive; see
[`modules/README.md`](../README.md).
