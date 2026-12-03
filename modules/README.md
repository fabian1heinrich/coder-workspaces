# Offline Coder modules

`Containerfile` builds a scratch payload from the pinned releases in
`modules.lock`, verifies every archive checksum, and uses a fixed image
timestamp for reproducible amd64 output.

The build rewrites the modules' `coder/coder` provider source to match the
filesystem mirror in `coder.Containerfile`. Zarf transports the digest-pinned
image into the internal registry. The publisher Job mounts it read-only at
`/opt/coder-modules` and copies each template's referenced module directories,
including supporting scripts and files, into `modules/` in that template archive.
Templates use literal `./modules/<name>` sources. The content revision includes
these files, so a module source change produces a new template version.

Coder stores that source snapshot with the template revision. Built-in
provisioners use the archive and the control plane's offline provider mirror;
they need no modules-image mount or module registry access. The publisher only
assembles and uploads files; it does not run OpenTofu.

`kubernetes-workspace/` is a repository-owned module. The publisher copies it
into each template archive, which resolves it through the relative
`./kubernetes-workspace` path; the module image contains only upstream modules.
It creates a workspace's persistent home claim, agent Secret, and Deployment,
and derives their names and labels from the workspace identity. The pod
security contract, read-only OCI image volumes, and persistence boundary are
defined once for every template. It also owns the generic Secret wiring and
runtime credential-helper configuration for HTTP Git credentials. See its
[README](kubernetes-workspace/README.md) for the Kubernetes provider upgrade
check.

Module versions, source URLs, and checksums are maintained in `modules.lock`;
the matching OCI labels are in `Containerfile`. To upgrade a module, update
those pins and labels, rebuild or publish it, then update every registry-backed
Zarf consumer to the new digest and republish the templates. Existing template
revisions retain their bundled sources. A `kubernetes-workspace/` change requires a new
template publication, without rebuilding the upstream modules image. Production
keeps its pinned upstream module digest until that dependency is deliberately
upgraded.

Retained older templates with `/opt/coder-modules/...` sources still require
their legacy control-plane mount. Migrate workspaces and retire those revisions
before removing it. Keep image digests while retained releases reference them.
