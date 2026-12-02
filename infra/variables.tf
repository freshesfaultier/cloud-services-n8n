# Die Standardwerte gelten für unser gemeinsames Deployment. Andere Werte nur
# für ein eigenes Deployment setzen, siehe terraform.tfvars.example.

variable "flavor_name" {
  type        = string
  description = "OpenStack-Flavor für Controller und Worker"
  default     = "m1.medium"
}

variable "worker_count" {
  type        = number
  description = "Anzahl der Worker-Knoten"
  # Der Controller nimmt wegen seines Taints keine Anwendungen an. Ein Worker
  # mit 4 GB RAM und 8 GB RKE2-Volume reicht nicht für Argo CD, n8n und den
  # Monitoring-Stack zusammen, es drohen DiskPressure und Evictions.
  default = 2
}

variable "registry_mirror" {
  type        = string
  description = "Registry-Mirror für die Knoten, leer lassen für Docker Hub direkt"
  # Harbor des Fachbereichs, nur im Hochschulnetz erreichbar
  default = "https://harbor.cs.hs-fulda.de"
}
