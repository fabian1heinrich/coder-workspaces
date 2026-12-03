#!/bin/sh
# Prepare the Python environment on the persistent home volume before the
# Coder agent starts. This is Python-image startup; the platform's extension
# sync runs separately from the mounted code-server payload.
#
# Usage: sync-python-environment <venv-path>
# Managed project images sync the venv exactly to their locked configuration.
# The plain runtime creates the venv once and reuses it. An empty path skips
# Python setup.
set -eu

python_config_dir="${CODER_PYTHON_CONFIG_DIR:-/opt/project-config}"
python_environment="${1:-}"

[ -n "${python_environment}" ] || exit 0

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
  printf 'sync-python-environment: managed Python project configuration is incomplete or unreadable\n' >&2
  exit 1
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
    raise SystemExit(f"sync-python-environment: invalid Python environment at {sys.argv[1]}")
print(f"sync-python-environment: Python environment ready at {sys.prefix}", flush=True)
PY
