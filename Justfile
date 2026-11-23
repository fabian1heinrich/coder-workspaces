cluster := env("KIND_CLUSTER", "dev")
kind_runner := if os() == "linux" { "systemd-run --scope --user -p Delegate=yes" } else { "" }
export BUILD_DIR := env("BUILD_DIR", justfile_directory() / ".cache/build")

# Package production from published, digest-pinned images.
package-production-registry: (_production "all" "registry")

# Build local images and package them for production.
package-production-local: (_production "all" "local")

# Build the publication package and copy it to an existing transport directory.
copy destination: (_production "publish" "registry" destination)

# Build and copy both production packages using published pins.
copy-all destination: (_production "all" "registry" destination)

# Build and copy both production packages using local images.
copy-all-local destination: (_production "all" "local" destination)

# Build and package the complete local development platform.
package-dev-local: (_package "dev" "local" BUILD_DIR)

[positional-arguments]
_production $mode $source *destination:
    #!/usr/bin/env bash
    set -euo pipefail
    umask 0022
    changes="$(git status --porcelain)"
    if [[ -n "$changes" ]]; then
      echo "Production releases must be built from a clean worktree." >&2
      exit 1
    fi
    revision="$(git rev-parse HEAD)"
    release="$(git show -s --format=%cd --date=format:%Y.%m.%d "$revision")-g${revision:0:12}"
    bundle_name="$release-$mode-$source"
    releases="$BUILD_DIR/releases"
    mkdir -p -- "$releases"
    bundle="$(mktemp -d "$releases/.$bundle_name.XXXXXX")"
    staging=""
    trap 'rm -rf -- "$bundle" ${staging:+"$staging"}' EXIT
    if (( $# > 2 )); then
      media_root="$(realpath -e -- "$3")/coder-workspaces"
      media_dir="$media_root/$bundle_name"
      install -d -m 0755 -- "$media_root" "$media_dir"
      staging="$(mktemp -d "$media_root/.copy.XXXXXX")"
    fi

    cp release/{Justfile,README.md,zarf-config.yaml} "$bundle/"
    cp release/envrc "$bundle/.envrc"
    cp release/env.example "$bundle/.env.example"
    sed -i -e "s/###RELEASE_ID###/$release/g" -e "s/###IMAGE_SOURCE###/$source/g" "$bundle/Justfile"
    printf 'release_id=%s\ngit_revision=%s\nimage_source=%s\n' "$release" "$revision" "$source" > "$bundle/RELEASE-METADATA"
    just _package "$mode" "$source" "$bundle" "$release"

    # The fresh bundle contains only shipped files, including the two dotfiles.
    shopt -s dotglob
    (cd -- "$bundle" && sha256sum ./* > SHA256SUMS)
    chmod 0755 "$bundle"
    chmod 0644 "$bundle"/*
    if [[ -n "$staging" ]]; then
      cp --preserve=mode -- "$bundle"/* "$staging/"
    fi
    target="$releases/$bundle_name"
    rm -rf -- "$target"
    mv -T -- "$bundle" "$target"
    printf 'Release: %s\n' "$target"
    if [[ -n "$staging" ]]; then
      mv -f -- "$staging"/* "$media_dir/"
      sync -f "$media_dir"
      printf 'Copied release: %s\n' "$media_dir"
    fi

_package $mode $source $output $release="":
    #!/usr/bin/env bash
    set -euo pipefail
    args=(--architecture amd64 --confirm --output "$output")
    mirror_args=(--flavor "$source")
    if [[ "$source" == local ]]; then
      just _build-images "$mode"
      archive_dir="$(realpath -e -- "$BUILD_DIR")"
      args+=(--set "BUILD_DIR_FROM_ROOT=${archive_dir#/}")
    else
      mirror_args+=(--registry-override registry.invalid=ghcr.io)
    fi
    archive_digest() { skopeo inspect "oci-archive:$archive_dir/$1.oci.tar" | jq -er .Digest; }

    images="$(FLAVOR="$source" zarf tools yq -r '
      .components[] | select(.only.flavor == strenv(FLAVOR)) | .name as $component |
      (.images // [.imageArchives[].images[]]) | .[] | [$component, .] | @tsv
    ' release/images.zarf.yaml)"
    while read -r component image; do
      path="${image#registry.invalid/}"
      path="${path%%[@:]*}"
      name="${path##*/}"
      key="$(printf '%s_IMAGE' "$name" | tr '[:lower:]-' '[:upper:]_')"
      if [[ "$source" == local ]]; then
        digest="$(archive_digest "$name")"
      else
        digest="${image##*@}"
      fi
      pin="$key=$path@$digest"
      args+=(--set "$pin")
      [[ "$mode" != dev ]] || continue
      printf '%s\n' "$pin" >> "$output/RELEASE-METADATA"
      if [[ "$component" == project-images ]]; then
        KEY="$key" IMAGE="$path@$digest" zarf tools yq -i '.package.deploy.set[strenv(KEY)] = strenv(IMAGE)' "$output/zarf-config.yaml"
      fi
    done <<< "$images"

    if [[ "$mode" == dev ]]; then
      digest="$(archive_digest coder)"
      zarf package create dev/zarf.yaml --flavor local --set "CODER_IMAGE_DIGEST=${digest#sha256:}" "${args[@]}"
      exit
    fi
    args+=(--set "RELEASE_ID=$release")
    if [[ "$mode" == all ]]; then
      zarf package create release/images.zarf.yaml "${mirror_args[@]}" "${args[@]}"
    fi
    zarf package create release/zarf.yaml "${args[@]}"

_build-images $mode:
    #!/usr/bin/env bash
    set -euo pipefail
    umask 0022
    mkdir -p -- "$BUILD_DIR"
    build() (
      name="$1" file="$2"
      shift 2
      image="registry.invalid/fabian1heinrich/coder-workspaces/$name:local"
      podman build --layers --platform linux/amd64 --timestamp 315532800 --file "$file" --tag "$image" "$@" .
      archive="$BUILD_DIR/$name.oci.tar"
      tmp="$(mktemp "$archive.XXXXXX")"
      trap 'rm -f -- "$tmp"' EXIT
      podman save --format oci-archive --output "$tmp" "$image"
      chmod 0644 "$tmp"
      mv -- "$tmp" "$archive"
    )

    python=workspaces/python/images/python.Containerfile
    build coder-modules modules/Containerfile
    build publisher publisher.Containerfile
    build code-server workspaces/python/images/code-server.Containerfile
    build python-vsix workspaces/python/extensions/python-extensions.Containerfile
    build python-workspace "$python" --target runtime
    build k8s-workspace workspaces/k8s-dev/image/Containerfile
    build k8s-vsix workspaces/k8s-dev/extensions/k8s-extensions.Containerfile
    jq -r '.[].name' workspaces/python/projects.json | while IFS= read -r project; do
      build "$project" "$python" --target project --build-arg "PROJECT=$project"
    done
    if [[ "$mode" == dev ]]; then build coder coder.Containerfile; fi

# Create the local kind cluster.
create-kind-cluster:
    {{ kind_runner }} env KIND_EXPERIMENTAL_PROVIDER=podman kind create cluster --name {{ quote(cluster) }} --config dev/kind.yaml

# Delete the local kind cluster.
delete-kind-cluster:
    kind delete cluster --name {{ quote(cluster) }}
