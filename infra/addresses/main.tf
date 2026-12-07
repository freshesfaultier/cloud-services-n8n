# Feste Floating IP für den Eingang des Clusters (Gateway mit Traefik)
#
# Traefik bekommt sie als Adresse seines Load Balancers, die Hostnamen der
# Dienste enthalten sie (n8n-staging.<ip-mit-strichen>.sslip.io). Deshalb liegt
# sie nicht in infra/: Ein terraform destroy dort soll sie nicht löschen, damit
# jeder Neuaufbau wieder dieselbe Adresse bekommt. Siehe README.md.

variable "floating_ip_pool" {
  type        = string
  description = "Externes Netz, aus dem die Floating IP kommt"
  default     = "ext_net"
}

resource "openstack_networking_floatingip_v2" "gateway" {
  pool        = var.floating_ip_pool
  description = "n8n-gateway: feste Adresse für Traefik (infra/addresses/)"

  lifecycle {
    # Ein versehentliches terraform destroy bricht ab. Zum bewussten Löschen
    # auf false setzen, siehe README.md
    prevent_destroy = true
  }
}

output "address" {
  description = "Die feste Adresse, Wert für loadBalancerIP von Traefik"
  value       = openstack_networking_floatingip_v2.gateway.address
}

output "sslip_suffix" {
  description = "Endung der Hostnamen, z. B. n8n-staging.<sslip_suffix>"
  value       = "${replace(openstack_networking_floatingip_v2.gateway.address, ".", "-")}.sslip.io"
}
