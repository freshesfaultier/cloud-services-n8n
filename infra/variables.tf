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
  # Der Controller nimmt wegen seines Taints keine Anwendungen an. Auf zwei
  # Workern mit je 4 GB RAM blieben mit Argo CD, Monitoring und n8n in Staging
  # und Produktion keine 2 GB frei. Mit drei Workern passt alles noch auf zwei,
  # wenn einer ausfällt oder für Updates geleert wird (N+1). Einen Worker mehr
  # legt Terraform dazu, die bestehenden Knoten bleiben unberührt.
  default = 3
}

variable "registry_mirror" {
  type        = string
  description = "Registry-Mirror für die Knoten, leer lassen für Docker Hub direkt"
  # Harbor des Fachbereichs, nur im Hochschulnetz erreichbar
  default = "https://harbor.cs.hs-fulda.de"
}
