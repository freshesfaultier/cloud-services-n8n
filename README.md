# n8n als Cloud-Service

Gruppe 8 im Modul Cloud Services (AI1034), WiSe 2026/27, Hochschule Fulda.

Wir betreiben die Workflow-Automatisierung n8n als eigenen Cloud-Service, mit Infrastruktur als Code.

## Zweck

## Architektur

## Repo-Struktur

| Ordner             | Inhalt                                              |
| ------------------ | --------------------------------------------------- |
| [`app/`](app/)     | n8n-Image und lokaler Start mit Docker Compose      |
| [`infra/`](infra/) | Terraform für die Infrastruktur im OpenStack NetLab |
| [`k8s/`](k8s/)     | Deployment im Kubernetes-Cluster                    |
| [`docs/`](docs/)   | Diagramme und Betriebshinweise                      |

## Voraussetzungen

## Deploy

Reihenfolge für einen Neuaufbau. Die Befehle stehen in den verlinkten Anleitungen, jeder Schritt setzt den vorigen voraus.

| Schritt | Wer, wie oft | Anleitung |
| ------- | ------------ | --------- |
| 1. Werkzeuge installieren, `clouds.yaml`, CA-Datei, S3-Schlüssel und SSH-Schlüssel einrichten | jede Person einmal | [`infra/`: Voraussetzungen](infra/README.md#voraussetzungen), [Einmal pro Person](infra/README.md#einmal-pro-person) |
| 2. Bucket für den Terraform-State und feste Floating IP für den Eingang anlegen | einmal pro OpenStack-Projekt | [`infra/`: Einmal für die Gruppe](infra/README.md#einmal-für-die-gruppe), [`infra/addresses/`](infra/addresses/README.md) |
| 3. Cluster bauen: `terraform init`, `plan`, `apply` in `infra/` | bei jedem Neuaufbau | [`infra/`: Deploy](infra/README.md#deploy) |
| 4. kubeconfig holen und setzen | jede Person nach jedem Neuaufbau | [`infra/`: kubeconfig](infra/README.md#kubeconfig) |
| 5. Admin-Passwort von Argo CD setzen. Argo CD selbst installiert sich mit Schritt 3 | bei jedem Neuaufbau | [`k8s/argocd/`: Installation](k8s/argocd/README.md#installation), [Passwort setzen](k8s/argocd/README.md#nach-einer-neuen-installation-passwort-setzen) |

Prüfen nach Schritt 4 und 5:

```
kubectl get nodes
kubectl -n argocd get pods
```

Erwartet werden vier Knoten mit `Ready`, ein Controller und drei Worker, und alle Argo-CD-Pods `Running`. `terraform apply` ist fertig, bevor die Worker im Cluster auftauchen: cloud-init installiert auf ihnen erst Updates, dann startet RKE2. Nach einigen Minuten sind sie `Ready`.

Zum Abbau dieselben Anleitungen in umgekehrter Reihenfolge: erst [Argo CD](k8s/argocd/README.md#teardown), dann der [Cluster](infra/README.md#teardown). Für ein Deployment in einem anderen OpenStack-Projekt siehe [`infra/`: Eigenes Deployment](infra/README.md#eigenes-deployment-in-einem-anderen-projekt).

n8n und das Monitoring kommen als eigene Schritte dazu, sobald sie im Repo liegen.

## Konfiguration

## Betrieb

## Troubleshooting
