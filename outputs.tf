output "vm_id" {
  value = azurerm_linux_virtual_machine.main.id
}

output "app_service_id" {
  value = azurerm_linux_web_app.main.id
}

output "aks_cluster_id" {
  value = azurerm_kubernetes_cluster.main.id
}
