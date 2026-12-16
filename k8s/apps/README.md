# apps

Die Applications für Argo CD, nach dem Muster „App of Apps“. Die Application `root` aus [`k8s/bootstrap/argocd-apps.yaml`](../bootstrap/argocd-apps.yaml) beobachtet diesen Ordner. Jede `.yaml`-Datei hier beschreibt eine Application, die Argo CD dann selbst anlegt und synchronisiert.

| Datei | Application | Inhalt |
| ----- | ----------- | ------ |
| [`sealed-secrets.yaml`](sealed-secrets.yaml) | `sealed-secrets` | Controller für verschlüsselte Secrets in `kube-system`, siehe [`k8s/sealed-secrets/`](../sealed-secrets/) |
| [`traefik.yaml`](traefik.yaml) | `traefik` | Eingang des Clusters über die Gateway API, feste IP `10.32.6.31`, siehe [`k8s/traefik/`](../traefik/) |
| [`kube-prometheus-stack.yaml`](kube-prometheus-stack.yaml) | `kube-prometheus-stack` | Prometheus, Alertmanager und Grafana in `monitoring`, dazu die Dateien aus [`k8s/monitoring/`](../monitoring/) |
| [`loki.yaml`](loki.yaml) | `loki` | speichert die Logs in `logging`, siehe [`k8s/monitoring/`](../monitoring/) |
| [`alloy.yaml`](alloy.yaml) | `alloy` | sammelt die Logs aller Pods für Loki, siehe [`k8s/monitoring/`](../monitoring/) |
| [`n8n-staging.yaml`](n8n-staging.yaml) | `n8n-staging` | n8n und PostgreSQL aus unserem Chart [`k8s/n8n/`](../n8n/) in `n8n-staging`, Auto-Sync |
| [`n8n-prod.yaml`](n8n-prod.yaml) | `n8n-prod` | dasselbe Chart in `n8n-prod`, folgt einem Git-Tag statt `main`, siehe [Freigabe nach Produktion](../n8n/README.md#freigabe-nach-produktion) |
| [`apparmor-signals.yaml`](apparmor-signals.yaml) | `apparmor-signals` | Übergangslösung: erlaubt Signale in Containern auf Ubuntu 26.04, siehe [`k8s/apparmor-signals/`](../apparmor-signals/) |

## Neue Anwendung hinzufügen

1. Eine Datei `<name>.yaml` mit einer `Application` anlegen, `metadata.namespace: argocd`
2. Committen und pushen
3. `root` übernimmt sie nach spätestens drei Minuten, schneller mit REFRESH in der Oberfläche

Argo CD liest nur `.yaml`-, `.yml`- und `.json`-Dateien, diese README stört also nicht.

Eine Datei löschen entfernt die Application, denn `root` synchronisiert mit `prune`. Ausnahme ist `n8n-prod`: Die Annotation `Prune=false` schützt die Datenbank der Produktion, die Application bleibt stehen, und `root` zeigt `OutOfSync`. Ob dabei auch ihre Ressourcen verschwinden, hängt am Finalizer der Application, siehe [`k8s/argocd/README.md`](../argocd/README.md#teardown).
