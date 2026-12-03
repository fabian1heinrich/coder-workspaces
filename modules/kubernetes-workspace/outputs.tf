output "home_claim_id" {
  description = "Resource ID of the persistent home claim."
  value       = kubernetes_persistent_volume_claim_v1.home.id
}

output "home_claim_name" {
  description = "Name of the persistent home claim."
  value       = kubernetes_persistent_volume_claim_v1.home.metadata[0].name
}

output "ephemeral_storage" {
  description = "Effective ephemeral storage request and limit and the /tmp size limit, for workspace metadata."
  value = {
    request   = var.ephemeral_storage_request
    limit     = var.ephemeral_storage_limit
    tmp_limit = var.tmp_size_limit
  }
}
