# The workspace's Kubernetes resources and their identity come from the
# repository-owned shared module bundled in the template archive, so this
# template declares only what is specific to a Kubernetes operations workspace.
module "workspace" {
  source = "./kubernetes-workspace"

  namespace = var.namespace
  # Opts workspace Pods into network policies for approved Kubernetes APIs.
  extra_labels = { "com.coder.network-api" = "true" }

  home_storage_class = var.home_storage_class
  home_storage_size  = local.home_storage_size

  workspace_image        = var.image
  code_server_image      = var.code_server_image
  vsix_image             = var.vsix_image
  image_pull_secret_name = var.image_pull_secret_name

  cpu    = local.cpu_limit
  memory = local.memory_limit

  # Users keep their kubeconfig in the persistent home directory. The Pod does
  # not receive a Kubernetes ServiceAccount token.
  read_only_root_filesystem = true

  platform_ca_config_map_name = var.platform_ca_config_map_name
  git_auth_mode               = local.repository == "" ? "anonymous" : var.git_auth_mode
  git_base_url                = var.git_base_url
  git_credentials_secret_name = var.git_credentials_secret_name

  # The image needs no startup of its own; the module syncs extensions.
  agent_init_script = coder_agent.main.init_script
  agent_token       = coder_agent.main.token
}
