locals {
  default_home_disk_size = 20

  workspace_sizes = {
    small = {
      display_name = "Small"
      cpu          = 1
      memory       = 2
    }
    standard = {
      display_name = "Standard"
      cpu          = 2
      memory       = 4
    }
    large = {
      display_name = "Large"
      cpu          = 4
      memory       = 8
    }
  }

  repository        = trim(try(data.coder_parameter.repository[0].value, ""), "/")
  repository_parts  = local.repository == "" ? [] : split("/", local.repository)
  repository_name   = local.repository == "" ? "" : local.repository_parts[length(local.repository_parts) - 1]
  repository_url    = local.repository == "" ? "" : "${var.git_base_url}/${local.repository}.git"
  workspace_folder  = local.repository_name == "" ? "/home/coder" : "/home/coder/${local.repository_name}"
  git_branch        = local.repository == "" ? "" : try(data.coder_parameter.git_branch[0].value, var.default_git_branch)
  workspace_size    = local.workspace_sizes[data.coder_parameter.workspace_size.value]
  cpu_limit         = tostring(data.coder_parameter.customize_specs.value ? data.coder_parameter.cpu[0].value : local.workspace_size.cpu)
  memory_limit      = "${data.coder_parameter.customize_specs.value ? data.coder_parameter.memory[0].value : local.workspace_size.memory}Gi"
  home_storage_size = "${data.coder_parameter.home_disk_size.value}Gi"
}
