terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
  required_version = ">= 1.3.0"
}

provider "azurerm" {
  features {}
}

# =============================================================================
#  RESOURCE GROUP (shared semua resource)
# =============================================================================

resource "azurerm_resource_group" "main" {
  name     = var.resource_group
  location = var.location
}

# =============================================================================
#  VIRTUAL MACHINE
#  Stripped: hapus NSG + NSG association + Public IP
#  Alasan  : tidak diperlukan sebagai target alert, hemat 2 resource
# =============================================================================

resource "azurerm_virtual_network" "vm" {
  name                = "vnet-${var.vm_name}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  address_space       = ["10.0.0.0/16"]
}

resource "azurerm_subnet" "vm" {
  name                 = "snet-${var.vm_name}"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.vm.name
  address_prefixes     = ["10.0.1.0/24"]
}

resource "azurerm_public_ip" "vm" {
  name                = "pip-${var.vm_name}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = "Standard"
  allocation_method   = "Static"
}

resource "azurerm_network_interface" "vm" {
  name                = "nic-${var.vm_name}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = azurerm_subnet.vm.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.vm.id
  }
}

resource "azurerm_linux_virtual_machine" "main" {
  name                            = var.vm_name
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  size                            = var.vm_size
  admin_username                  = var.vm_admin_username
  admin_password                  = var.vm_admin_password
  disable_password_authentication = false
  network_interface_ids           = [azurerm_network_interface.vm.id]

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts-gen2"
    version   = "latest"
  }

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_network_security_group" "vm" {
  name                = "nsg-${var.vm_name}"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location

  security_rule {
    name                       = "SSH"
    priority                   = 1001
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "vm" {
  subnet_id                 = azurerm_subnet.vm.id
  network_security_group_id = azurerm_network_security_group.vm.id
}

# =============================================================================
#  APP SERVICE
#  Stripped: hapus logs block, identity, app_settings
#  Alasan  : tidak diperlukan sebagai target alert
# =============================================================================

resource "azurerm_service_plan" "main" {
  name                = var.asp_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  os_type             = "Linux"
  sku_name            = var.asp_sku
}

resource "azurerm_linux_web_app" "main" {
  name                = var.app_service_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  service_plan_id     = azurerm_service_plan.main.id
  https_only          = true

  site_config {}
}

# =============================================================================
#  AKS CLUSTER
#  Stripped (ini yang paling banyak hemat waktu):
#    ✂ azurerm_log_analytics_workspace  → hemat ~5-8 menit
#    ✂ oms_agent block                  → butuh workspace, ikut dihapus
#    ✂ azure_policy_enabled = true      → addon berat, hemat ~3-5 menit
#    ✂ maintenance_window_auto_upgrade  → tidak perlu untuk scaffolding
#    ✂ upgrade_settings                 → tidak perlu
#    ✂ network_profile                  → pakai default kubenet
#    ✂ enable_auto_scaling              → fixed node_count = 1, lebih cepat
# =============================================================================

resource "azurerm_kubernetes_cluster" "main" {
  name                = var.aks_cluster_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  dns_prefix          = var.aks_cluster_name

  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  default_node_pool {
    name       = "systempool"
    node_count = 1
    vm_size    = var.aks_node_vm_size # minimal Standard_DS2_v2 untuk AKS system pool
  }

  identity {
    type = "SystemAssigned"
  }

  # Matikan semua addon agar provision lebih cepat
  http_application_routing_enabled = false
  azure_policy_enabled             = false
}

# =============================================================================
#  JALANKAN ALERT SCRIPTS — setelah semua resource siap
# =============================================================================

# resource "null_resource" "run_alerts" {
#   depends_on = [
#     azurerm_linux_virtual_machine.main,
#     azurerm_linux_web_app.main,
#     azurerm_kubernetes_cluster.main,
#   ]

#   triggers = {
#     vm_id  = azurerm_linux_virtual_machine.main.id
#     app_id = azurerm_linux_web_app.main.id
#     aks_id = azurerm_kubernetes_cluster.main.id
#   }

#   provisioner "local-exec" {
#     command = "bash ${path.module}/scripts/alert_vm.sh && bash ${path.module}/scripts/alert_appservice.sh && bash ${path.module}/scripts/alert_aks.sh"
#     interpreter = ["PowerShell", "-Command"]
#     environment = {
#       RESOURCE_GROUP   = var.resource_group
#       VM_NAME          = var.vm_name
#       APP_SERVICE_NAME = var.app_service_name
#       ASP_NAME         = var.asp_name
#       AKS_CLUSTER_NAME = var.aks_cluster_name
#       EMAIL_TARGET     = var.email_target
#     }
#   }
# }
