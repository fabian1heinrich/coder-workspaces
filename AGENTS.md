# AGENTS.md

## Scope and priorities

This repository packages an air-gapped Coder platform for local development and
owns the independently released production workspaces. It owns the server,
reusable `publisher` image, Python workspace images, templates, publisher,
local aggregate package, and production publication and images packages.

Assume no public runtime internet. Artifacts must come from Zarf, an internal OCI
registry, or a documented internal source. Prioritize: secrets and air gap;
Coder Community Edition; layer ownership; and a lean `Justfile`.

## Coder constraints

- Target Coder Community Edition only. Exclude external provisioners, prebuilds,
  workspace proxies, HA, quotas, enforced scheduling, audit logging, AI Gateway, and Agent Firewall.
- Verify new features against current official Coder edition documentation.
- Use built-in provisioners. Put the offline Terraform provider mirror in the
  control-plane image and grant only required, namespace-scoped permissions,
  except the pinned Kubernetes provider's cluster-scoped, list-only CRD discovery.

## Architecture

Keep these layers separate and independently versioned:

- Workspace runtime: `workspaces/python/images/python.Containerfile`; one image based directly on
  the Microsoft Python dev container. Run as non-root `coder`; exclude code-server, extensions, and project deps.
  Keep templates base-image agnostic: any linux/amd64 glibc image with `/bin/sh`
  and `curl` or `wget` that runs as UID/GID 1000 must start a workspace. Never
  require repository scripts, a login shell, or an account name in the image.
- Workspace startup: platform startup ships with the mounted tooling, not the
  workspace image. `workspaces/sync-extensions.sh` lives in the code-server
  payload and `kubernetes-workspace` always runs it. Image-specific startup, such as
  the Python environment sync, belongs in that image and is invoked by name from
  `startup_commands`. Never embed startup logic in a template's pod manifest.
  Prefer image-time configuration over a startup step for fixed behaviour that
  the persistent home directory must not mask.
- code-server: `workspaces/python/images/code-server.Containerfile`; mount its OCI image read-only
  at `/opt/code-server`; configure the offline module with that prefix. The
  payload also carries `libexec/sync-extensions`.
- Extensions: `workspaces/python/extensions/python-extensions.Containerfile`; install the
  approved VSIX files with the pinned code-server at image build and mount that
  installed directory read-only at `/opt/vsix`. Never install extensions at
  workspace startup. The approved set is platform state: copy it from the
  payload when its fingerprint changes, and leave it alone when it does not.
- Persistence: mount `/home/coder` on persistent writable storage so repositories, caches, settings, environments, and extensions survive pod replacement.
- Local deployment: `dev/` owns the Community server package, publisher
  overlay, built-in provisioner permissions, network policy, PostgreSQL
  connection, and Helm values.
- Publisher runtime: `publisher.Containerfile` owns the reusable, generic Coder CLI runner. It carries no OpenTofu and no provider mirror.
- Modules/templates: `modules/` owns pinned OpenTofu OCI artifacts and the
  repository-owned `kubernetes-workspace` module; `workspaces/` owns the
  self-contained workspace templates. The publisher mounts the modules image
  read-only at `/opt/coder-modules` and bundles referenced upstream sources
  into each template under `./modules/` before hashing and uploading it.
  Built-in provisioners resolve these relative sources from the template
  archive; do not add a modules-image mount to the control plane.
  A template declares its parameters, agent, and metadata and delegates its
  Kubernetes resources, their names and labels, and the persistent home to
  `kubernetes-workspace`; never duplicate a pod spec or workspace identity
  between templates.
- Projects: `workspaces/python/projects.json` is the single project catalog.
  The build, the CI matrix, and the template derive from it, and a deployment
  enables entries through the per-project digest-pinned image variables.
- Publishing: `template-publisher/` owns the publisher script, shared Job, and
  shared lifecycle in `zarf.yaml`, imported by development and production.
  Publish with the Coder CLI and keep publication stateless and idempotent:
  name a version after the hash of the template files and published variables.
  Publication never updates existing workspaces; administrators move selected
  workspaces to a new template version manually in the Coder UI.
  Do not reintroduce a state backend, lock, or resource import. Credentials
  remain environment-owned.
- Distribution: `dev/zarf.yaml` deploys the complete local platform
  from locally built OCI archives, with its publisher overlay in `dev/publisher/`.
  Development imports the `local` flavor of the image components from
  `release/images.zarf.yaml`. Keep its `registry` and `local` flavors grouped
  into runtimes, modules, tooling, projects, and publisher. Production packaging
  selects published digest-pinned images or local OCI archives with `--flavor`.
  Keep those three packaging entry points in the root `Justfile`.
  `copy` builds only the publication package from published pins; `copy-all`
  and `copy-all-local` build both production packages. Keep local bundles
  separate by release identity, package selection, and image source.
- Production: both flavors of `release/images.zarf.yaml` are mirror-only;
  `release/zarf.yaml` is deployed
  with `zarf package deploy --connected` so independently mirrored image
  references are not imported or rewritten, and carries the publisher script,
  its Job and identity, and the template payload. Its overlay is in
  `release/publisher/`. Keep the release inputs directly under `release/`:
  `Justfile`, `README.md`, and `zarf-config.yaml` are copied onto release media;
  `envrc` and `env.example` become `.envrc` and `.env.example` only in the bundle.
  The release README owns operator instructions; maintainer layout, build, and
  transfer documentation belongs in the root README. Do not reintroduce Flux
  objects, a Flux OCI source, or `${}` substitution. Keep the fixed namespace,
  pull Secret, Git auth, and branch contract in the templates and manifests;
  expose only deployment-specific values as Zarf variables. The publishing
  token is created manually and supplied through the sensitive `CODER_TOKEN`
  deploy variable using `--set-variables`. The copied release's `just publish`
  forwards `ZARF_VAR_CODER_TOKEN` from its environment to that flag. Non-secret
  deployment values use native `zarf-config.yaml`. The package applies a regular
  auth Secret and replaces the previous publisher Job on each deployment.
  The token remains in the Secret and Helm release history; the operator revokes
  it in Coder after every attempt. Never put token values in source, release
  media, or configuration files. Do not add Secret cleanup hooks.
  The consuming platform owns the registry, Git access, project images, and
  resources required by the fixed contract. Mirror the modules image before
  publication and grant the publisher's pull Secret access to it; the package
  mounts that image in the publisher Job. Actual workspace resources remain
  in the independently configured Coder namespace.

## Air-gap and Kubernetes rules

- Use read-only Kubernetes OCI image volumes for `/opt/code-server` and `/opt/vsix`; never copy them with init containers.
- Treat `spec.volumes[].image` support, any `ImageVolume` gate, and executable
  mounts as prerequisites. Record checks in `workspaces/README.md`; align Coder's README.
- Pin deployed images and mirrored artifacts by digest or checksum; never use mutable tags such as `latest`.
- Declare every runtime artifact in Zarf or document its pre-seeded source. Never download publicly, refresh package managers, or contact marketplaces at workspace startup.
- Set explicit requests and limits with restricted pod defaults: non-root, no privilege escalation, and dropped capabilities.
- Keep secrets out of images, packages, and committed manifests.
- Keep the standalone local development package at `0.1.0`, and omit
  `metadata.version` from definitions used only for imports. Standalone packages
  may also supply imported components; their package metadata is not inherited.
  Derive production publication and images package versions from committed `HEAD` as
  `YYYY.MM.DD-g<12-character-sha>`. Never overwrite a published production
  release.

## Working conventions

- Use `zarf.yaml` for the primary definition in each owning directory and package
  flavors for image source variants. Give additional definitions descriptive
  names ending in `.zarf.yaml`. Keep package metadata names descriptive for
  transferred archives.
- Keep the root `Justfile` to compact build, packaging, release, deployment,
  and kind-cluster helpers. Prefer a short Just recipe over a long README shell
  block, but do not hide operations in wrapper scripts. Public recipes take no
  positional arguments except the copy recipes' required destination; otherwise
  use distinct names and environment variables.
  Do not add metadata extraction, lockfile maintenance, one-off helpers, local
  validation, lint, test, render, smoke-test, or preflight recipes.
- Keep the root, `modules/`, `workspaces/`, `template-publisher/`, and `dev/`
  READMEs concise and point repeated mechanics to `Justfile`.
- Record artifact source, exact version or commit, and checksum in its owning
  Containerfile, package definition, or lock file. Put provenance and upgrade
  steps in the owning domain README.
- Include changed artifacts in Zarf and update every consumer to its digest or checksum. Do not create a separate repository-wide version inventory.
- Update dependency and source pins when the requested artifact change requires it; third-party chart versions are dependency pins.
- Do not bump an artifact or package version unless the user explicitly requests or approves the bump. Workspace image SemVer tags are mutable publishing aliases; deployments and packages must remain digest-pinned. Before deleting a superseded digest, confirm that no retained template revision, release metadata, Zarf package, or deployed workspace references it.
- Do not edit production release identities by hand. Release builds derive
  them from committed `HEAD`; explicit dependency, image, and template version
  changes remain scoped to their owning files.
- Backward compatibility is not required; prefer the clean current interface.

## Validation

Local development does not include validation. Inspect the diff after a change,
but do not run or add builds, linters, renderers, tests, package inspection, or
cluster checks unless the user explicitly asks for them or a failure must be
diagnosed. Keep any requested check narrowly scoped and out of the `Justfile`.

CI validates container images only. The publisher, ConfigMap payloads, and
templates have no automated checks: a name that must stay in sync across the
Job, a template's variables, and a ConfigMap payload is verified by reading the
diff. Broken HCL, a missing required variable, and an unresolvable module fail
at publication.

## Principle

Platform tooling is immutable and centrally distributed through OCI and Zarf; user and project state is writable and persistent.
