# apps

Die Applications für Argo CD, nach dem Muster „App of Apps“. Die Application `root` aus [`k8s/bootstrap/argocd-apps.yaml`](../bootstrap/argocd-apps.yaml) beobachtet diesen Ordner. Jede `.yaml`-Datei hier beschreibt eine Application, die Argo CD dann selbst anlegt und synchronisiert.

| Datei | Application | Inhalt |
| ----- | ----------- | ------ |
| [`sealed-secrets.yaml`](sealed-secrets.yaml) | `sealed-secrets` | Controller für verschlüsselte Secrets in `kube-system`, siehe [`k8s/sealed-secrets/`](../sealed-secrets/) |
| [`traefik.yaml`](traefik.yaml) | `traefik` | Eingang des Clusters über die Gateway API, feste IP `10.32.6.31`, siehe [`k8s/traefik/`](../traefik/) |

## Neue Anwendung hinzufügen

1. Eine Datei `<name>.yaml` mit einer `Application` anlegen, `metadata.namespace: argocd`
2. Committen und pushen
3. `root` übernimmt sie nach spätestens drei Minuten, schneller mit REFRESH in der Oberfläche

Argo CD liest nur `.yaml`-, `.yml`- und `.json`-Dateien, diese README stört also nicht.

Eine Datei löschen entfernt die Application, denn `root` synchronisiert mit `prune`. Ob dabei auch ihre Ressourcen verschwinden, hängt am Finalizer der Application, siehe [`k8s/argocd/README.md`](../argocd/README.md#teardown).
