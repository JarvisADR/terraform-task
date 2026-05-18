# =============================================================================
#  VARIABLES — ubah nilai di terraform.tfvars
# =============================================================================

variable "resource_group" {
  type    = string
  default = "rg-jarvis"
}

variable "location" {
  type    = string
  default = "Southeast Asia"
}

variable "email_target" {
  type    = string
  default = "jarvis.adriel@ag-it.com"
}

# ─── VM ──────────────────────────────────────────────────────────────────────

variable "vm_name" {
  type    = string
  default = "vm-example"
}

variable "vm_size" {
  type    = string
  default = "Standard_D2s_v3" # lebih murah dari D2s_v3, cukup untuk scaffolding
}

variable "vm_admin_username" {
  type    = string
  default = "azureuser"
}

variable "vm_admin_password" {
  type      = string
  sensitive = true
  default   = "Ch@ngeMe123!"
}

# ─── App Service ─────────────────────────────────────────────────────────────

variable "asp_name" {
  type    = string
  default = "asp-example"
}

variable "asp_sku" {
  type    = string
  default = "B1" # tier paling murah, cukup untuk scaffolding
}

variable "app_service_name" {
  type    = string
  default = "app-example"
}

# ─── AKS ─────────────────────────────────────────────────────────────────────

variable "aks_cluster_name" {
  type    = string
  default = "aks-example"
}

variable "aks_node_vm_size" {
  type    = string
  default = "Standard_D2s_v3" # minimum yang support untuk AKS system node pool
}
