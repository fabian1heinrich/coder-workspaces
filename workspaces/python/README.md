# Python workspace

An air-gapped Python 3.13 development environment with code-server, approved
extensions, persistent user state, and optional access to a deployment-owned
Git service.

`projects.json` supplies project descriptions, recommended sizes, and the local
build and CI matrix. Template variables and package wiring are explicit. Each
project has an independently versioned image with a locked uv environment;
see [`images/README.md`](images/README.md). Images contain no application source.

The immutable **Project** selector always offers `sandbox` and adds an entry
for every catalog project whose per-project image variable the deployment
supplies as `path@sha256:<digest>` within the sandbox image's registry. An empty
image disables the project. Each project has its own image and repository variables,
so it preselects the repository, source revision, image, and recommended size
as one consistent profile. When a Git service is configured, every project
reveals editable repository and source revision controls with the profile
values prefilled. Selecting `sandbox` additionally lets the user set the
workspace, code-server, and VSIX payload images. Image
references are paths within the deployment-owned registry: the template
prepends the registry from its default workspace image and requires every
selection to be digest-pinned. A custom workspace image only needs the
[workspace image contract](../README.md#runtime-behavior); it needs no
repository scripts. Custom code-server and VSIX payloads must keep the
repository-owned layouts: `libexec/sync-extensions` in code-server, and an
extensions directory installed by the matching code-server in the VSIX image.
These choices provide sandbox flexibility; an internal digest pin does not by
itself establish platform approval. The supplied VSIX set is a managed baseline,
and unchanged payloads preserve user changes to the installed extensions.

To add a project:

1. Add its catalog entry and `images/<name>/{pyproject.toml,uv.lock}`. Include
   `ipykernel` in its development dependencies for notebook support. Local image
   builds and the CI matrix follow automatically.
2. Add its image/repository variables in `variables.tf`, its profile in
   `locals.tf`, and the matching entries under `data.python.yaml` in each
   publisher overlay's `variables.yaml`.
3. Add its image to the `project-images` component in both flavors of
   `release/images.zarf.yaml`. The root Justfile derives its image variable from
   the image name. Add its development image constant and deployment inputs
   to `dev/zarf.yaml`, and its production
   inputs to `release/zarf.yaml` and `release/zarf-config.yaml`.

A catalog entry alone does not enable a project in a deployed template.

## Using the workspace

- Choose `sandbox` to select your workspace, code-server, and extension images,
  or choose a project to use its fixed images.
- Choose a Small, Standard, or Large workspace size. Enable **Customize
  specifications** to set CPU, memory, and dotfiles independently. The persistent
  home disk slider appears above Customize and is an independent, increase-only
  setting.
- code-server, the web terminal, and SSH start in the selected repository, or
  `/home/coder` when none is selected.
- The default sandbox image creates a plain `/home/coder/.venv` on first use
  and reuses it on later starts. A custom sandbox image supplies its own tools.
- Managed projects sync their locked dependencies, including the Jupyter kernel,
  from the image's offline cache into `/home/coder/.venv` on every start.
  Open or create an `.ipynb` file in a managed project to run a notebook. If prompted,
  choose **Select Kernel** → **Python Environments** and select
  `/home/coder/.venv/bin/python`.

`code-server-settings.json` supplies the default interpreter
`/home/coder/.venv/bin/python`, disables extension-managed terminal activation,
and sets offline editor defaults and basic whitespace settings. The existing
code-server module merges these keys into its persistent User settings on startup;
no settings-copy script is needed. Repository settings can override User settings.
A workspace with a previously selected Python interpreter may need **Python:
Select Interpreter** once, because the extension remembers that selection
separately from its default. New terminals activate the environment through
image-owned shell hooks. Zsh activates once at its first prompt, after persistent
dotfiles have set their PATH and theme, so web terminals and SSH do not depend on
the editor extension.

The published `git_auth_mode` selects anonymous access, a generic Kubernetes
Secret, or Coder external auth. No option is tied to a particular Git service
or deployment tool.

## Persistence and offline behavior

Everything under `/home/coder` persists across workspace stops and pod
replacement, including repositories, virtual environments, caches, settings,
and extensions. `/tmp` is ephemeral and is cleared when the pod is replaced.

The home disk can be increased when the StorageClass supports expansion; it
cannot be reduced. Public package registries and extension marketplaces are
unavailable, so use the image, approved extensions, or internal artifact
services.
