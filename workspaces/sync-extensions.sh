#!/bin/sh
# Reconcile the approved VS Code-compatible extension set before the Coder
# agent starts. This script ships inside the code-server payload image, so any
# workspace image gets it through the read-only /opt/code-server mount.
#
# The approved set is platform state: the VSIX payload image carries it already
# installed by code-server at build time, and it is copied from the read-only
# /opt/vsix image volume whenever that payload changes, so an extension
# withdrawn from the set cannot survive in the persistent home directory. An
# unchanged payload is not copied again, and all other state under the home
# directory is left untouched.
set -eu

vsix_dir="${CODER_VSIX_DIR:-/opt/vsix}"
extensions_dir="${CODER_EXTENSIONS_DIR:-${HOME}/.local/share/code-server/extensions}"
payload_marker=".coder-vsix-payload"

# The shared Pod module supplies the digest of this exact image volume. It
# identifies changed contents even when all file names and sizes stay equal.
fingerprint="${CODER_VSIX_IMAGE_DIGEST:?CODER_VSIX_IMAGE_DIGEST is required}"
if [ ! -d "${vsix_dir}" ] || [ ! -r "${vsix_dir}" ] || [ ! -x "${vsix_dir}" ]; then
  printf 'sync-extensions: VSIX payload directory is missing or unreadable: %s\n' "${vsix_dir}" >&2
  exit 1
fi

if [ "$(cat "${extensions_dir}/${payload_marker}" 2>/dev/null || true)" = "${fingerprint}" ]; then
  exit 0
fi

# Payloads hold an installed extensions directory, not .vsix archives.
for archive in "${vsix_dir}"/*.vsix; do
  if [ -e "${archive}" ]; then
    printf 'sync-extensions: %s holds .vsix archives; rebuild it with the installed payload layout\n' "${vsix_dir}" >&2
    exit 1
  fi
done

staging="${extensions_dir}.staging"
previous="${extensions_dir}.previous"
# Recover the previous set if an interrupted swap left only the backup.
if [ ! -e "${extensions_dir}" ] && [ -d "${previous}" ]; then
  mv -- "${previous}" "${extensions_dir}"
fi
rm -rf -- "${staging}" "${previous}"
mkdir -p -- "${staging}"
# A plain copy replaces a per-extension install. code-server resolves the
# entries in extensions.json relative to the directory, so the copied set works
# at its new location. An empty payload intentionally installs an empty set,
# withdrawing every previously managed extension.
cp -R -- "${vsix_dir}/." "${staging}/"
printf '%s\n' "${fingerprint}" > "${staging}/${payload_marker}"

# Swap the complete set into place so a partially installed directory is
# never observed, and the previous set disappears with it.
mkdir -p -- "$(dirname -- "${extensions_dir}")"
if [ -d "${extensions_dir}" ]; then
  mv -- "${extensions_dir}" "${previous}"
fi
mv -- "${staging}" "${extensions_dir}"
rm -rf -- "${previous}"
