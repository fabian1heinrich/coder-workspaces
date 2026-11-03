#!/bin/sh
# Reconcile image-owned workspace state before the Coder agent starts: the
# approved VS Code-compatible extension set and any opted-in Python environment.
#
# The approved set is platform state: it is rebuilt from the read-only
# /opt/vsix image volume whenever that payload changes, so a VSIX withdrawn
# from the set cannot survive in the persistent home directory. An unchanged
# payload is not reinstalled, and all other state under /home/coder is left
# untouched.
set -eu

vsix_dir="${CODER_VSIX_DIR:-/opt/vsix}"
code_server_prefix="${CODER_CODE_SERVER_PREFIX:-/opt/code-server}"
extensions_dir="${CODER_EXTENSIONS_DIR:-${HOME}/.local/share/code-server/extensions}"
payload_marker=".coder-vsix-payload"
python_config_dir="${CODER_PYTHON_CONFIG_DIR:-/opt/project-config}"
# Python templates pass the required environment path explicitly. A missing
# image environment variable must not silently skip Python initialization.
python_environment="${1:-}"

sync_extensions() {
  # The shared Pod module supplies the digest of this exact image volume. It
  # identifies changed contents even when all file names and sizes stay equal.
  fingerprint="${CODER_VSIX_IMAGE_DIGEST:?CODER_VSIX_IMAGE_DIGEST is required}"
  if [ ! -d "${vsix_dir}" ] || [ ! -r "${vsix_dir}" ] || [ ! -x "${vsix_dir}" ]; then
    printf 'workspace-startup: VSIX payload directory is missing or unreadable: %s\n' "${vsix_dir}" >&2
    return 1
  fi

  if [ "$(cat "${extensions_dir}/${payload_marker}" 2>/dev/null || true)" = "${fingerprint}" ]; then
    return 0
  fi

  staging="${extensions_dir}.staging"
  previous="${extensions_dir}.previous"
  # Recover the previous set if an interrupted swap left only the backup.
  if [ ! -e "${extensions_dir}" ] && [ -d "${previous}" ]; then
    mv -- "${previous}" "${extensions_dir}"
  fi
  rm -rf -- "${staging}" "${previous}"
  mkdir -p -- "${staging}"
  # An empty mounted payload intentionally installs an empty set, withdrawing
  # every previously managed extension. A missing mount is an error above.
  for vsix in "${vsix_dir}"/*.vsix; do
    [ -e "${vsix}" ] || continue
    "${code_server_prefix}/bin/code-server" \
      --extensions-dir "${staging}" \
      --force \
      --install-extension "${vsix}"
  done
  printf '%s\n' "${fingerprint}" > "${staging}/${payload_marker}"

  # Swap the complete set into place so a partially installed directory is
  # never observed, and the previous set disappears with it.
  mkdir -p -- "$(dirname -- "${extensions_dir}")"
  if [ -d "${extensions_dir}" ]; then
    mv -- "${extensions_dir}" "${previous}"
  fi
  mv -- "${staging}" "${extensions_dir}"
  rm -rf -- "${previous}"
}

sync_python_environment() {
  # The Kubernetes operations template calls this without a Python path.
  [ -n "${python_environment}" ] || return 0

  if [ -r "${python_config_dir}/pyproject.toml" ] &&
    [ -r "${python_config_dir}/uv.lock" ]; then
    # uv sync creates a missing venv and restores the locked dependencies.
    UV_PROJECT_ENVIRONMENT="${python_environment}" \
      uv sync --offline --no-python-downloads \
        --project "${python_config_dir}" \
        --locked \
        --all-groups \
        --no-install-project
  elif [ -e "${python_config_dir}/pyproject.toml" ] ||
    [ -e "${python_config_dir}/uv.lock" ]; then
    printf 'workspace-startup: managed Python project configuration is incomplete or unreadable\n' >&2
    return 1
  elif [ ! -r "${python_environment}/pyvenv.cfg" ] ||
    [ ! -x "${python_environment}/bin/python" ]; then
    uv venv --offline --no-python-downloads \
      --python /usr/local/bin/python3 "${python_environment}"
  fi

  # Do not start the agent/editor with a missing or incorrectly located venv.
  "${python_environment}/bin/python" - "${python_environment}" <<'PY'
import os
import sys

if sys.prefix == sys.base_prefix or not os.path.samefile(sys.prefix, sys.argv[1]):
    raise SystemExit(f"workspace-startup: invalid Python environment at {sys.argv[1]}")
print(f"workspace-startup: Python environment ready at {sys.prefix}", flush=True)
PY
}

sync_extensions
sync_python_environment
