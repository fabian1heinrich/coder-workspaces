# Python images

`python.Containerfile` builds the plain Python 3.13 image offered by default in
the sandbox (`runtime` target). The `project` target extends that image with a
locked environment for each [catalog project](../projects.json). Each project
locks its Jupyter kernel alongside its other dependencies in its named directory.
These directories contain only `pyproject.toml` and `uv.lock`. The build and CI
use the catalog. Templates and packages declare each image explicitly. Follow the
[project addition steps](../README.md) when adding an entry.

The runtime derives from the digest-pinned Microsoft Python 3.13 Trixie dev
container. To upgrade it, update the exact `FROM` reference and matching
source-image label together. Build assertions preserve the `coder` account
contract.

The runtime includes digest-pinned uv 0.8.15. Only project images add an offline
dependency cache at `/opt/uv-cache`. Dependency preparation has its own build stage,
keyed by the Python and uv images plus the project's `pyproject.toml` and `uv.lock`.
Startup script, shell hook, and image-label changes reuse that stage. Local builds
enable layer caching. Changing dependency inputs or clearing the build cache
requires downloading again.

The Python template calls the image's `sync-python-environment` before the
agent, after the platform's extension sync. The sandbox passes the selected
image's `VIRTUAL_ENV` when set, and skips the call for an image without the
script; an empty value also skips Python setup. The supplied Python images
create the venv if absent, including in an existing home volume, and fail
startup if its interpreter cannot run from that location. The runtime exports
`VIRTUAL_ENV` and places the venv's `bin` first on `PATH`. Image-owned Bash and
Zsh hooks source its activation script; Zsh waits until the first prompt so
persistent dotfiles finish setting PATH and the theme first.
`UV_OFFLINE=true` and `UV_PYTHON_DOWNLOADS=never` prevent public downloads.
Managed images export `UV_PROJECT=/opt/project-config` and sync the environment
exactly to that lock on every start.
OCI labels record the image's SemVer release.

## Updating Python dependencies

Use exact versions under `[project].dependencies` and `[dependency-groups]`.
Regenerate `uv.lock` with uv 0.8.15 on a connected host in the project directory,
then commit it alongside `pyproject.toml`; do not edit the lockfile by hand.
The image build's `uv sync --locked` rejects inconsistent inputs. CI no longer
requires a GitHub App or pushes lockfile commits into pull requests.

CI publishes `sha-<commit>` traceability tags and mutable SemVer aliases for
each image. The release manifest records the build tag and digest. Workspace
Pods pull by digest.
Keep older digests while a template revision, release, package, or workspace
uses them.
