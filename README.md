# Air-gapped Coder platform

This repository packages Coder Community Edition and two workspace templates
for disconnected Kubernetes. Platform tooling is distributed through OCI and
Zarf; workspace state persists under `/home/coder`.

## Repository layout

| Path                                                  | Responsibility                                                              |
| ----------------------------------------------------- | --------------------------------------------------------------------------- |
| [`modules/`](modules/README.md)                       | Pinned Coder modules packaged as one OCI image                              |
| [`workspaces/`](workspaces/README.md)                 | Runtime images and the `python-workspace` and `k8s-dev` templates           |
| [`template-publisher/`](template-publisher/README.md) | Publisher script, shared Job, and Zarf publication lifecycle                |
| [`dev/`](dev/README.md)                               | Complete local package in `zarf.yaml`, control plane, and publisher overlay |
| [`release/`](release/README.md)                       | Production packages and the operator handoff                                |

## Requirements

- An amd64 Kubernetes cluster with OCI image volumes, a default StorageClass,
  and a CNI that enforces `NetworkPolicy`.
- A connected Linux/amd64 packaging host with Bash, direnv, Git, Just, jq,
  sha256sum, Zarf 0.83 or later, and `kubectl`. Local image builds also require
  Podman and Skopeo; the local cluster recipes use kind 0.33.0 with the pinned
  [local profile](dev/README.md).

See [workspace requirements](workspaces/README.md#cluster-requirements) before
deployment. Deployment and workspace startup require no public internet.

## Setup

```sh
cp .env.example .env
direnv allow
```

There are three packaging commands:

| Command                            | Result                                                         |
| ---------------------------------- | -------------------------------------------------------------- |
| `just package-production-registry` | Both production packages using published, pinned images        |
| `just package-production-local`    | Both production packages using images built from this checkout |
| `just package-dev-local`           | Complete development platform using local image builds         |

Development output is directly under `$BUILD_DIR`; production assembly and
transfer are described below. `just --list` also includes kind-cluster helpers.

## Local deployment

Follow the [development workflow](dev/README.md) to build and deploy the local
platform.

Forward the Coder service with
`kubectl -n coder port-forward service/coder 8080:80`, then sign in at
`http://localhost:8080` as `admin@coder.local`. The proof-of-concept password
is `CoderZarf123?!`; override `CODER_ADMIN_PASSWORD` for every non-ephemeral
deployment.

The local package is a proof of concept without high availability, backups,
recovery, or monitoring.

## Production release

`coder-workspaces-artifacts` mirrors images into an existing registry;
`coder-workspaces-publish` publishes both templates into an existing Coder
Community deployment. Only the publication package is deployed, with
`--connected` to preserve the internal image references.

| Release input                                  | Responsibility                                     |
| ---------------------------------------------- | -------------------------------------------------- |
| `release/zarf.yaml`                            | Template publication package                       |
| `release/images.zarf.yaml`                     | Mirror package with `registry` and `local` flavors |
| `release/publisher/`                           | Production overlay for the shared publisher        |
| `release/Justfile`, `release/zarf-config.yaml` | Operator commands and non-secret deployment inputs |
| `release/envrc`, `release/env.example`         | Copied as `.envrc` and `.env.example`              |
| `release/README.md`                            | Operator instructions copied into the bundle       |

The disconnected environment stays inactive in the repository because its
source file is named `envrc`. Publication imports the lifecycle from
`template-publisher/zarf.yaml`. Development imports the `local` components from
`release/images.zarf.yaml`; package metadata is not inherited, so it retains
version `0.1.0`. Image flavors group runtimes, modules, tooling, projects, and
publisher images together; the development server and Git repositories stay in
`dev/`.

### Build and transfer

Production packaging requires a clean, committed checkout and derives the
release ID from `HEAD` as `YYYY.MM.DD-g<12-character-sha>`. The production
packaging commands above create both packages under
`$BUILD_DIR/releases/<release>-all-registry` or `<release>-all-local`.

To build and copy directly to an existing transport directory, choose one:

| Command                              | Packages built and copied                    | Directory under the destination               |
| ------------------------------------ | -------------------------------------------- | --------------------------------------------- |
| `just copy /path/to/media`           | Publication only, using published pins       | `coder-workspaces/<release>-publish-registry` |
| `just copy-all /path/to/media`       | Publication and images, using published pins | `coder-workspaces/<release>-all-registry`     |
| `just copy-all-local /path/to/media` | Publication and images, built locally        | `coder-workspaces/<release>-all-local`        |

Every copy command requires a destination and rebuilds its selected packages.
`copy` skips image builds and image packaging; use it when all pinned images
are already mirrored. Its local bundle lives at
`$BUILD_DIR/releases/<release>-publish-registry`, separate from full bundles.
Local image builds reuse cached layers and need no registry push.

Each bundle contains the selected packages, operator files, `RELEASE-METADATA`,
and `SHA256SUMS`. Packaging binds the shipped Justfile to the exact package
filenames, including the image package's `-registry` or `-local` suffix.
Assembly uses a temporary directory and replaces its local bundle only after
success; a failed build leaves the previous bundle intact and stops copying.

Packaging generates `SHA256SUMS` once. Copying stages that manifest with the
payload before replacing matching shipped files, including the shipped config.
Operator files such as `.env` and `kubeconfig` retain their permissions and stay
outside the checksums. Release directories on media are `0755`; shipped files
and local bundle files are `0644`, including with a restrictive umask. Run as
your normal user with write access to the destination; its ownership and ancestor
permissions remain unchanged.

The registry flavor records each production image as `path:sha-<commit>@sha256:<digest>`.
Both flavors write `path@sha256:<digest>` into publication inputs and
`RELEASE-METADATA`. Local builds take the digest from each OCI archive.
The deployment registry qualifies these paths. Image versions are independent
of the Zarf package version. Preserve old digests while any
retained template revision, package, release, or workspace references them.

Follow the [shipped operator instructions](release/README.md) to mirror and
publish. The consuming platform supplies the credentials, namespaces, registry,
Git access, and [workspace prerequisites](workspaces/README.md#cluster-requirements).
The publisher bundles module sources into each template revision; publication
never updates existing workspaces automatically.

## Image CI

One workflow builds the image matrix on image-input changes. Projects come from
`workspaces/python/projects.json`; BuildKit caching handles unchanged images.
Pull requests build only; pushes and manual runs on `main` also publish.
The same build options apply to both. Locked `uv sync` inside project builds
rejects stale lockfiles; CI does not rewrite branches or need a lockfile bot.

To promote an image whose digest changed, copy its `:sha-<commit>@sha256:<digest>`
suffix from the successful `main` build summary into the matching `registry`
entry in `release/images.zarf.yaml`. Commit the selected pins and package from
that clean commit. Local production packaging uses the checkout's image sources directly.

Templates require the publisher to supply image references; they have no
public-registry fallbacks. Template and publisher validation happens at publication.
