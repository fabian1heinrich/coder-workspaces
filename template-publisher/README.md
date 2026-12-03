# Template publisher

This directory owns the publisher script, shared Job, and Zarf publication
lifecycle used by development and production. The consuming environment
supplies credentials and platform values.

Publication is a Coder API operation performed with the Coder CLI, so the
publisher keeps no state: no backend, no lock, and no imported resources. A
template version is named `<template version>-<content revision>`, where the
content revision hashes the template's files together with the exact variables
file passed to the CLI. Staging copies ConfigMap keys, including
`.terraform.lock.hcl`, without Kubernetes' `..data` or timestamp directories.
It then copies each referenced `./modules/<name>` directory from the read-only
modules image at `/opt/coder-modules`, including its supporting files. The
repository-owned module remains bundled separately at `./kubernetes-workspace`.
Module contents participate in the same hash as the template's own files.
Re-running the Job with unchanged input finds that version already active and
publishes nothing; a changed file or image digest produces a new version.
`PUBLISH_ID` appends a suffix for republishing
identical content. After a push or reuse, the publisher checks that the expected
version is successful and active.

The dependency lockfile is still required: Coder's built-in provisioner runs
OpenTofu against the uploaded template and verifies provider versions and hashes
from the offline mirror. The publisher itself runs only the Coder CLI.

The publisher manages `python-workspace` and `k8s-dev` through two explicit
`publish_template()` calls. Each overlay owns one `variables.yaml` ConfigMap,
with Zarf placeholders and three file entries: `common.yaml`, `python.yaml`,
and `k8s-dev.yaml`. The Job mounts them read-only at `/source/variables`.
The script concatenates the shared entries with the selected template's
entries into a writable file, then hashes that exact file and passes it to
`coder templates push --variables-file`.

Each entry is a flat YAML mapping with string values, including explicit empty
strings. Keep keys distinct between common and template entries; there is no
override layer. Put a key in `common.yaml` only when both templates declare it
and use the same value. Keep the YAML `|` block style so each entry ends with a
newline. Runtime and tooling images are required inputs, so a missing image
fails publication. Check keys against each template's `variables.tf` when
changing them. Formatting changes also change the hash.

`base/` contains the reusable Job, its egress policy, the publisher source
ConfigMap, and a ServiceAccount with no Kubernetes permissions and no mounted
token. ConfigMap keys are the file names the templates expect, so the Job
mounts each ConfigMap as a directory. Each consumer supplies the
`template-publisher-variables` ConfigMap in `variables.yaml` and
patches only runtime details such as the publisher image. The token remains a
Secret referenced directly by the Job.

Both overlays also pin the Job's modules image volume. Production uses
`REGISTRY` plus the package's `CODER_MODULES_IMAGE` constant, already included
in the artifacts package; `zot-reader` must allow that image to be pulled.
Development uses the corresponding local archive through Zarf. Publication
reads only the mounted sources and the internal Coder API, with no public fetches.

Both packages import `zarf.yaml` for Job replacement, completion
waiting, health checks, and failure diagnostics. The imported definition has
no package version or environment inputs; consumers supply their manifest
overlay and require the component. The native Zarf wait requires
`Complete=True` and allows 11 minutes, covering the Job's 10-minute deadline;
a running or failed Job cannot satisfy it.

The local overlay is `dev/publisher/`; the production overlay is
`release/publisher/`. Local development owns its publisher namespace,
while production requires the consuming platform to create the selected
publisher namespace. The publisher namespace is independent of the workspace
namespace.

Template description and icon are set when a template is first created.
Later description changes need
`coder templates edit`, because that command submits the full template metadata
and would otherwise overwrite the scheduling and access settings that the
deployment owns.

Set the template version in `base/publish.sh`. Use the [local Zarf
commands](../dev/README.md).

Publication does not update existing workspaces; an administrator performs those
updates in the Coder UI. Production supplies a manually created token through the
sensitive `CODER_TOKEN` deploy variable. The copied release's `just publish`
forwards `ZARF_VAR_CODER_TOKEN` to `--set-variables`. The package applies a regular
auth Secret, replaces the previous Job, and waits for completion. The Secret and
Helm release history retain the token value; the operator revokes the API token
in Coder after every attempt. Mirror the digest-pinned images first; see the
[production release workflow](../release/README.md).
