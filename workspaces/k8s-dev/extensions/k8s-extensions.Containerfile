# syntax=docker/dockerfile:1.6

FROM ghcr.io/coder/code-server@sha256:ccd326184d71efc5ebb94155eda7bb30153902342a35dbc8525450d81aa55012 AS installer

ARG TARGETARCH

RUN mkdir -p \
  /home/coder/vsix \
  /tmp/code-server-data \
  /tmp/code-server-extensions

COPY --chmod=0444 workspaces/k8s-dev/extensions/k8s-extensions.lock /tmp/k8s-extensions.lock

# Preserve lock order because the Kubernetes extension depends on YAML.
RUN set -eu; \
  if [ "${TARGETARCH}" != "amd64" ]; then \
  printf 'Unsupported extension architecture: %s (only amd64 is supported)\n' "${TARGETARCH}" >&2; \
  exit 1; \
  fi; \
  extension_count=0; \
  while IFS='|' read -r extension_id version platform expected_sha256 download_url; do \
  case "${extension_id}" in ''|'#'*) continue ;; esac; \
  extension_count=$((extension_count + 1)); \
  artifact="/home/coder/vsix/$(printf '%03d' "${extension_count}")-${extension_id}-${version}.vsix"; \
  printf 'Fetching %s@%s (%s)\n' "${extension_id}" "${version}" "${platform}"; \
  curl --compressed --fail --show-error --silent --location \
  "${download_url}" --output "${artifact}"; \
  printf '%s  %s\n' "${expected_sha256}" "${artifact}" | sha256sum --check --status; \
  done < /tmp/k8s-extensions.lock; \
  test "$(find /home/coder/vsix -maxdepth 1 -type f -name '*.vsix' | wc -l)" -eq "${extension_count}"

# Installing every local VSIX with networking disabled proves that the bundle
# is compatible with this code-server release and includes hard dependencies.
# The installed directory is the payload, so workspace creation copies it
# instead of installing each extension again.
RUN --network=none set -eu; \
  expected_extension_count=$(find /home/coder/vsix -maxdepth 1 -type f -name '*.vsix' | wc -l); \
  for extension in /home/coder/vsix/*.vsix; do \
  code-server \
  --user-data-dir /tmp/code-server-data \
  --extensions-dir /tmp/code-server-extensions \
  --install-extension "${extension}"; \
  done; \
  test "$(code-server \
  --user-data-dir /tmp/code-server-data \
  --extensions-dir /tmp/code-server-extensions \
  --list-extensions | wc -l)" -eq "${expected_extension_count}"; \
  chmod -R u+rwX,go+rX,go-w /tmp/code-server-extensions

FROM scratch

ARG IMAGE_VERSION=0.1.0

LABEL org.opencontainers.image.title="Coder Kubernetes approved extension set" \
  org.opencontainers.image.description="Offline VS Code extensions, installed by code-server, for the Kubernetes operations workspace" \
  org.opencontainers.image.source="https://github.com/fabian1heinrich/coder-workspaces" \
  org.opencontainers.image.version="${IMAGE_VERSION}" \
  io.coder.extension-set="k8s" \
  io.coder.code-server.version="4.135.0" \
  io.coder.code-server.image="ghcr.io/coder/code-server@sha256:ccd326184d71efc5ebb94155eda7bb30153902342a35dbc8525450d81aa55012"

COPY --from=installer --chown=1000:1000 /tmp/code-server-extensions/ /
