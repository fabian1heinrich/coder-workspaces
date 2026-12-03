# The workspace's Kubernetes resources and their identity come from the
# repository-owned shared module bundled in the template archive, so this
# template declares only what is specific to a Python workspace.
module "workspace" {
  source = "./kubernetes-workspace"

  namespace = var.namespace

  home_storage_class = var.home_storage_class
  home_storage_size  = local.home_storage_size

  workspace_image        = local.workspace_image
  code_server_image      = local.code_server_image
  vsix_image             = local.vsix_image
  image_pull_secret_name = var.image_pull_secret_name

  cpu    = local.cpu_limit
  memory = local.memory_limit

  # Managed project images sync the venv from their writable /opt/uv-cache.
  read_only_root_filesystem = false

  platform_ca_config_map_name = var.platform_ca_config_map_name
  git_auth_mode               = local.repository == "" && local.dotfiles_url == "" ? "anonymous" : var.git_auth_mode
  git_base_url                = var.git_base_url
  git_credentials_secret_name = var.git_credentials_secret_name

  # Managed project images always provide the Python environment sync. A
  # sandbox image runs it only if it has one, so any image can be selected.
  startup_commands = [(
    local.is_sandbox
    ? "if command -v sync-python-environment >/dev/null 2>&1; then sync-python-environment \"$${VIRTUAL_ENV:-}\"; fi"
    : "sync-python-environment /home/coder/.venv"
  )]
  agent_init_script = coder_agent.main.init_script
  agent_token       = coder_agent.main.token
}
