# k8s

Deployment im Kubernetes-Cluster.

| Ordner                 | Inhalt                                              |
| ---------------------- | --------------------------------------------------- |
| [`bootstrap/`](bootstrap/) | was der Cluster von Anfang an mitbringt, wird per Terraform beim Bau installiert |
| [`argocd/`](argocd/)   | Argo CD, deployt die Anwendungen aus diesem Repo    |
| [`apps/`](apps/)       | Applications für Argo CD, nach dem Muster „App of Apps“ |
| [`sealed-secrets/`](sealed-secrets/) | verschlüsselte Secrets: Bedienung, Schlüssel sichern und zurückspielen |
| [`traefik/`](traefik/) | Eingang des Clusters: Gateway API, feste IP, Anwendungen anbinden |
| [`monitoring/`](monitoring/) | Prometheus, Grafana, Loki und Alloy: Aufbau, Zugang, eigene Alarmregeln, Abbau |
| [`n8n/`](n8n/) | unser Helm-Chart für n8n und PostgreSQL: Aufbau, Entscheidungen, Zugang, Secrets, Prüfen, Abbau |
| [`apparmor-signals/`](apparmor-signals/) | Übergangslösung für Ubuntu 26.04: Signale zwischen Prozessen in Containern erlauben, bis RKE2 den Fix mitbringt |
