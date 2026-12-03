#!/usr/bin/env bash
# Publish the repository-owned templates with the Coder CLI.
#
# Publication is stateless and idempotent. A template version is named after
# the hash of the template's files and of the variables it is published with,
# so unchanged input republishes nothing and no backend, lock, or imported
# state is needed to decide that.
set -euo pipefail
umask 077

coder="${CODER_CLI:-/opt/coder}"
template_version=0.1.0
source_dir="${PUBLISHER_SOURCE_DIR:-/source}"
kubernetes_workspace_source_dir="${PUBLISHER_KUBERNETES_WORKSPACE_SOURCE_DIR:-/source/kubernetes-workspace}"
modules_source_dir="${PUBLISHER_MODULES_SOURCE_DIR:-/opt/coder-modules}"
work_dir="${PUBLISHER_WORK_DIR:-/workspace/templates}"
publish_id="${PUBLISH_ID:-}"

# /workspace is an emptyDir, so the writable home the CLI expects is created
# at runtime rather than baked into the image.
mkdir -p -- "${HOME:?HOME is required}"

: "${CODER_TOKEN:?CODER_TOKEN is required}"
: "${CODER_URL:?CODER_URL is required}"
export CODER_SESSION_TOKEN="${CODER_TOKEN}"
export CODER_URL

# Copy flat ConfigMap keys, including .terraform.lock.hcl, but never Kubernetes'
# ..data or ..timestamp directories. Dereference each key into a regular file.
copy_payload() {
  local source="$1" destination="$2" file
  if [[ ! -d "${source}" ]]; then
    echo "Missing template payload directory: ${source}" >&2
    return 1
  fi
  mkdir -p -- "${destination}"
  chmod 0755 "${destination}"
  for file in "${source}"/* "${source}"/.[!.]*; do
    [[ -f "${file}" ]] || continue
    cp -L -- "${file}" "${destination}/"
    chmod 0644 "${destination}/${file##*/}"
  done
}

# Upstream modules arrive through a pinned, read-only OCI image. Copy complete
# directories for the template's literal ./modules/<name> sources, including
# scripts and other files used by file() or templatefile().
bundle_modules() {
  local staged="$1" module
  mkdir -p -- "${staged}/modules"
  while IFS= read -r module; do
    cp -RL -- "${modules_source_dir}/${module}" "${staged}/modules/${module}"
  done < <(
    sed -nE 's/^[[:space:]]*source[[:space:]]*=[[:space:]]*"\.\/modules\/([a-z0-9_-]+)".*/\1/p' "${staged}"/*.tf |
      LC_ALL=C sort -u
  )
  chmod -R u=rwX,go=rX "${staged}/modules"
}

# The revision covers the template files and the published variable values, so
# a changed image digest produces a new version just as a changed file does.
content_revision() {
  local staged="$1" variables_file="$2"
  {
    (cd -- "${staged}" && find . -type f -exec sha256sum {} + | LC_ALL=C sort -k2) || return
    sha256sum <"${variables_file}"
  } | sha256sum | cut -c1-12
}

version_row() {
  local name="$1" version="$2"
  "${coder}" templates versions list "${name}" --column name,id,status,active |
    awk -v version="${version}" '$1 == version { print }'
}

# The expected version hashes the files and supplied variables, including every
# image reference. Check activation after both a push and an idempotent reuse;
# a successful CLI invocation alone is not evidence that this version is active.
verify_active() {
  local name="$1" version="$2" row actual id active status
  row="$(version_row "${name}" "${version}")"
  read -r actual id status active <<<"${row}"
  if [[ "${actual}" != "${version}" || -z "${id}" || "${active}" != Active || "${status}" != Succeeded ]]; then
    echo "Template ${name} did not activate expected version ${version}: ${row:-missing version}." >&2
    exit 1
  fi
  printf 'Verified template %s active version %s (%s)\n' "${name}" "${version}" "${id}"
}

publish_template() {
  local name="$1" subdirectory="$2" variables_source="$3" icon="$4" description="$5"
  local staged="${work_dir}/${name}" revision version created row status active
  local variables_file="${work_dir}/.${name}-variables.yaml"

  rm -rf -- "${staged}"
  copy_payload "${source_dir}/${subdirectory}" "${staged}"
  copy_payload "${kubernetes_workspace_source_dir}" "${staged}/kubernetes-workspace"
  bundle_modules "${staged}"
  # These flat YAML mappings have disjoint keys and end with a newline.
  # Hash and publish the same assembled file, including explicit empty values.
  cat -- "${source_dir}/variables/common.yaml" "${variables_source}" >"${variables_file}"
  revision="$(content_revision "${staged}" "${variables_file}")"
  version="${template_version}-${revision}${publish_id:+-${publish_id}}"
  created=true
  row=""
  if grep -Fxq "${name}" <<<"${template_names}"; then
    created=false
    row="$(version_row "${name}" "${version}")"
  fi
  if [[ -n "${row}" ]]; then
    read -r _ _ status active <<<"${row}"
    if [[ "${status}" != Succeeded ]]; then
      echo "Existing version ${version} of template ${name} is not successful: ${row}." >&2
      exit 1
    fi
    if [[ "${active}" == Active ]]; then
      echo "Template ${name} already serves ${version}."
    else
      echo "Promoting existing version ${version} of template ${name}."
      "${coder}" templates versions promote \
        --template "${name}" --template-version "${version}"
    fi
  else
    echo "Publishing version ${version} of template ${name}."
    "${coder}" templates push "${name}" \
      --directory "${staged}" \
      --name "${version}" \
      --activate \
      --yes \
      --variables-file "${variables_file}"
    # The pinned CLI needs a separate call for creation metadata. Repeating it
    # later would overwrite scheduling and access settings owned elsewhere.
    if [[ "${created}" = true ]]; then
      "${coder}" templates edit "${name}" \
        --description "${description}" \
        --icon "${icon}" \
        --yes
    fi
  fi
  verify_active "${name}" "${version}"
}

# Fetch the existing names once. API failures stop publication instead of being
# treated as a missing template/version.
template_names="$("${coder}" templates list --column name | awk '{ print $1 }')"
publish_template python-workspace python-template \
  "${source_dir}/variables/python.yaml" /icon/python.svg \
  'Air-gapped Python workspaces on Kubernetes'
publish_template k8s-dev k8s-dev-template \
  "${source_dir}/variables/k8s-dev.yaml" /icon/k8s.svg \
  'Air-gapped workspace for operating Kubernetes clusters'
