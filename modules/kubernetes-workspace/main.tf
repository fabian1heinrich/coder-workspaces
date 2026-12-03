# The Kubernetes side of a Coder workspace: its Deployment, agent Secret, and
# persistent home, shared by every template in this repository so that the
# workload identity, the pod security contract, the read-only OCI image
# volumes, and the persistence boundary are defined exactly once.
#
# kubernetes_deployment_v1 does not expose the ImageVolumeSource schema in the
# pinned provider. kubernetes_manifest uses the target cluster's OpenAPI schema
# instead, which allows read-only OCI image volumes without init-container
# copies. See README.md for the provider upgrade check.

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

locals {
  workspace_id      = data.coder_workspace.me.id
  start_count       = data.coder_workspace.me.start_count
  owner_email       = data.coder_workspace_owner.me.email
  deployment_name   = "coder-${local.workspace_id}"
  home_claim_name   = "coder-${local.workspace_id}-home"
  agent_secret_name = "${local.deployment_name}-agent"

  # A Deployment selector is immutable. It carries only the stable workspace
  # identity so that a workspace rename or a username change cannot invalidate
  # an existing Deployment.
  selector_labels = {
    "app.kubernetes.io/name" = "coder-workspace"
    "com.coder.workspace.id" = local.workspace_id
  }

  # Identity labels are applied last, so template labels can add to them but
  # never replace the selector or workspace identity.
  labels = merge(var.extra_labels, local.selector_labels, {
    "app.kubernetes.io/instance" = "coder-workspace-${local.workspace_id}"
    "app.kubernetes.io/part-of"  = "coder"
    "com.coder.resource"         = "true"
    "com.coder.workspace.name"   = data.coder_workspace.me.name
    "com.coder.user.id"          = data.coder_workspace_owner.me.id
    "com.coder.user.username"    = data.coder_workspace_owner.me.name
  })

  # A saved sandbox selection can include a tag before the digest. Strip it
  # from the Pod's pull reference while preserving registry ports.
  image_tag_before_digest = "/:[^/@:]+@/"

  # Platform payloads are mounted read-only; only /home/coder and /tmp are
  # writable, which is what keeps user state separable from platform state.
  base_volume_mounts = [
    {
      name      = "home"
      mountPath = "/home/coder"
    },
    {
      name      = "code-server"
      mountPath = "/opt/code-server"
      readOnly  = true
    },
    {
      name      = "vsix"
      mountPath = "/opt/vsix"
      readOnly  = true
    },
    {
      name      = "tmp"
      mountPath = "/tmp"
    },
  ]

  ca_volume_mounts = var.platform_ca_config_map_name == "" ? [] : [
    {
      name      = "platform-root-ca"
      mountPath = "/etc/coder/ca"
      readOnly  = true
    },
  ]

  base_volumes = [
    {
      name = "home"
      persistentVolumeClaim = {
        claimName = kubernetes_persistent_volume_claim_v1.home.metadata[0].name
      }
    },
    {
      name = "code-server"
      image = {
        reference  = replace(var.code_server_image, local.image_tag_before_digest, "@")
        pullPolicy = "IfNotPresent"
      }
    },
    {
      name = "vsix"
      image = {
        reference  = replace(var.vsix_image, local.image_tag_before_digest, "@")
        pullPolicy = "IfNotPresent"
      }
    },
    {
      name = "tmp"
      emptyDir = {
        sizeLimit = var.tmp_size_limit
      }
    },
  ]

  ca_volumes = var.platform_ca_config_map_name == "" ? [] : [
    {
      name = "platform-root-ca"
      configMap = {
        name = var.platform_ca_config_map_name
      }
    },
  ]

  base_environment = concat(
    [
      {
        name = "CODER_AGENT_TOKEN"
        valueFrom = {
          secretKeyRef = {
            name = local.agent_secret_name
            key  = "token"
          }
        }
      },
      {
        name  = "CODER_VSIX_IMAGE_DIGEST"
        value = split("@", var.vsix_image)[1]
      },
      {
        name  = "CODER_AGENT_DEVCONTAINERS_ENABLE"
        value = "false"
      },
      # The persistent home is mounted here regardless of the image's own
      # account layout. The login shell stays image-owned.
      {
        name  = "HOME"
        value = "/home/coder"
      },
      # An unroutable gallery keeps code-server from reaching a marketplace; the
      # approved set arrives through the /opt/vsix image volume instead.
      {
        name = "EXTENSIONS_GALLERY"
        value = jsonencode({
          serviceUrl          = "http://127.0.0.1:9"
          itemUrl             = "http://127.0.0.1:9"
          resourceUrlTemplate = "http://127.0.0.1:9/{publisher}/{name}/{version}/{path}"
        })
      },
    ],
    # Git documents !-prefixed shell helpers as the container-friendly way to
    # consume credentials from environment variables without writing to disk.
    var.git_auth_mode == "secret" ? [
      {
        name  = "GIT_CONFIG_COUNT"
        value = "1"
      },
      {
        name  = "GIT_CONFIG_KEY_0"
        value = "credential.${var.git_base_url}.helper"
      },
      {
        name  = "GIT_CONFIG_VALUE_0"
        value = "!f() { [ \"$1\" != get ] || printf 'username=%s\\npassword=%s\\n' \"$WORKSPACE_GIT_USERNAME\" \"$WORKSPACE_GIT_PASSWORD\"; }; f"
      },
    ] : [],
    var.git_auth_mode == "secret" ? [
      {
        name = "WORKSPACE_GIT_USERNAME"
        valueFrom = {
          secretKeyRef = {
            name = var.git_credentials_secret_name
            key  = "username"
          }
        }
      },
      {
        name = "WORKSPACE_GIT_PASSWORD"
        valueFrom = {
          secretKeyRef = {
            name = var.git_credentials_secret_name
            key  = "password"
          }
        }
      },
    ] : [],
    var.platform_ca_config_map_name == "" ? [] : [
      {
        name  = "GIT_SSL_CAINFO"
        value = "/etc/coder/ca/platform-root-ca.pem"
      },
      {
        name  = "SSL_CERT_FILE"
        value = "/etc/coder/ca/platform-root-ca.pem"
      },
    ],
  )

  container_security_context = merge(
    {
      allowPrivilegeEscalation = false
      capabilities             = { drop = ["ALL"] }
      runAsNonRoot             = true
      runAsUser                = 1000
      runAsGroup               = 1000
      seccompProfile           = { type = "RuntimeDefault" }
    },
    var.read_only_root_filesystem ? { readOnlyRootFilesystem = true } : {},
  )

  # Platform startup ships with the mounted code-server payload, so every
  # workspace image gets it without carrying repository scripts. Optional
  # image-specific commands follow. The agent init script runs last because it
  # does not return.
  command_script = join("\n", concat(
    ["set -eu", "sh /opt/code-server/libexec/sync-extensions"],
    var.startup_commands,
    [var.agent_init_script],
  ))
}

resource "kubernetes_persistent_volume_claim_v1" "home" {
  metadata {
    name      = local.home_claim_name
    namespace = var.namespace
    labels    = local.labels
    annotations = {
      "com.coder.user.email" = local.owner_email
    }
  }

  wait_until_bound = false

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.home_storage_class == "" ? null : var.home_storage_class

    resources {
      requests = {
        storage = var.home_storage_size
      }
    }
  }
}

resource "coder_metadata" "home" {
  resource_id = kubernetes_persistent_volume_claim_v1.home.id
  icon        = "/icon/database.svg"

  item {
    key   = "Size"
    value = var.home_storage_size
  }

  item {
    key   = "Mount path"
    value = "`/home/coder`"
  }
}

# Match the Deployment lifecycle: stopping a workspace removes its token Secret
# while keeping the persistent home. The token remains in Coder-managed state.
resource "kubernetes_secret_v1" "agent" {
  count = local.start_count

  metadata {
    name      = local.agent_secret_name
    namespace = var.namespace
    labels    = local.labels
  }

  type = "Opaque"
  data = {
    token = var.agent_token
  }
}

resource "kubernetes_manifest" "workspace" {
  count = local.start_count

  manifest = {
    apiVersion = "apps/v1"
    kind       = "Deployment"
    metadata = {
      name        = local.deployment_name
      namespace   = var.namespace
      labels      = local.labels
      annotations = { "com.coder.user.email" = local.owner_email }
    }
    spec = {
      replicas                = 1
      # Do not retain old ReplicaSets with inline tokens from earlier templates.
      revisionHistoryLimit    = 0
      progressDeadlineSeconds = 300
      selector = {
        matchLabels = local.selector_labels
      }
      strategy = {
        type = "Recreate"
      }
      template = {
        metadata = {
          labels = local.labels
          # Secret-backed environment values are read at container creation.
          # A changed Secret must roll the Pod without exposing the token here.
          annotations = {
            "com.coder.agent-secret-version" = kubernetes_secret_v1.agent[count.index].metadata[0].resource_version
          }
        }
        spec = {
          automountServiceAccountToken = false
          enableServiceLinks           = false
          imagePullSecrets             = var.image_pull_secret_name == "" ? null : [{ name = var.image_pull_secret_name }]
          securityContext = {
            runAsUser           = 1000
            runAsGroup          = 1000
            runAsNonRoot        = true
            fsGroup             = 1000
            fsGroupChangePolicy = "OnRootMismatch"
            seccompProfile      = { type = "RuntimeDefault" }
          }
          containers = [
            {
              name            = "dev"
              image           = replace(var.workspace_image, local.image_tag_before_digest, "@")
              imagePullPolicy = "IfNotPresent"
              command         = ["sh", "-c", local.command_script]
              env             = concat(local.base_environment, var.environment)
              resources = {
                requests = {
                  cpu                 = var.cpu
                  memory              = var.memory
                  "ephemeral-storage" = var.ephemeral_storage_request
                }
                limits = {
                  cpu                 = var.cpu
                  memory              = var.memory
                  "ephemeral-storage" = var.ephemeral_storage_limit
                }
              }
              securityContext = local.container_security_context
              volumeMounts    = concat(local.base_volume_mounts, local.ca_volume_mounts)
            },
          ]
          volumes = concat(local.base_volumes, local.ca_volumes)
          affinity = {
            podAntiAffinity = {
              preferredDuringSchedulingIgnoredDuringExecution = [
                {
                  weight = 1
                  podAffinityTerm = {
                    topologyKey = "kubernetes.io/hostname"
                    labelSelector = {
                      matchExpressions = [
                        {
                          key      = "app.kubernetes.io/name"
                          operator = "In"
                          values   = ["coder-workspace"]
                        },
                      ]
                    }
                  }
                },
              ]
            }
          }
        }
      }
    }
  }

  depends_on = [kubernetes_persistent_volume_claim_v1.home]
}
