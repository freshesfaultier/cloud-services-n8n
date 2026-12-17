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
| [`.github/`](.github/workflows/) | Pipeline mit GitHub Actions: prüfen, Image bauen, testen und für Staging eintragen |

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
| 6. Schlüssel von Sealed Secrets zurückspielen. Ohne ihn fehlen alle Secrets aus dem Repo, etwa das Admin-Passwort von Grafana | bei jedem Neuaufbau | [`k8s/sealed-secrets/`: Schlüssel zurückspielen](k8s/sealed-secrets/README.md#nach-einem-neuaufbau-schlüssel-zurückspielen) |

Alles Weitere holt Argo CD aus [`k8s/apps/`](k8s/apps/): Sealed Secrets, Traefik, das [Monitoring](k8s/monitoring/README.md) mit Grafana unter <http://grafana.10-32-6-31.sslip.io> und [n8n](k8s/n8n/README.md) in Staging unter <http://n8n-staging.10-32-6-31.sslip.io> und in der Produktion unter <http://n8n.10-32-6-31.sslip.io>. Die Produktion bekommt nur Stände, die vorher in Staging liefen, über einen Git-Tag, siehe [Freigabe nach Produktion](k8s/n8n/README.md#freigabe-nach-produktion). Dazu kommt bis zu einem RKE2-Update die Übergangslösung [`apparmor-signals`](k8s/apparmor-signals/README.md), ohne die PostgreSQL auf Ubuntu 26.04 nicht startet.

Prüfen nach Schritt 4 und 5:

```
kubectl get nodes
kubectl -n argocd get pods
```

Erwartet werden vier Knoten mit `Ready`, ein Controller und drei Worker, und alle Argo-CD-Pods `Running`. `terraform apply` ist fertig, bevor die Worker im Cluster auftauchen: cloud-init installiert auf ihnen erst Updates, dann startet RKE2. Nach einigen Minuten sind sie `Ready`.

Zum Abbau dieselben Anleitungen in umgekehrter Reihenfolge: erst die Applications mit Load Balancer oder Volumes ([n8n](k8s/n8n/README.md#daten-und-abbau), [Traefik](k8s/traefik/README.md#abbau), [Monitoring](k8s/monitoring/README.md#abbau)), dann [Argo CD](k8s/argocd/README.md#teardown), dann der [Cluster](infra/README.md#teardown). Für ein Deployment in einem anderen OpenStack-Projekt siehe [`infra/`: Eigenes Deployment](infra/README.md#eigenes-deployment-in-einem-anderen-projekt).


## Konfiguration

## Betrieb

### Umgebungen und Freigabe

n8n läuft in zwei Umgebungen aus demselben Helm-Chart [`k8s/n8n/`](k8s/n8n/README.md), beide im selben Cluster:

| Umgebung | Adresse | folgt | Zweck |
| --- | --- | --- | --- |
| Staging | <http://n8n-staging.10-32-6-31.sslip.io> | Branch `main` | jede Änderung zuerst hier testen |
| Produktion | <http://n8n.10-32-6-31.sslip.io> | Git-Tag, seit 15.12.2026 `n8n-v1` | nur Stände, die in Staging liefen |

Eine Freigabe von Staging in die Produktion geht in drei Schritten, alle im Browser möglich:

1. Änderung auf `main` bringen, Argo CD spielt sie in Staging ein, dort testen. Die Commit-ID, die in Staging läuft, zeigt Argo CD.
2. Auf GitHub unter „Releases“ ein Release mit der nächsten Version anlegen, etwa `n8n-v2`, und als Ziel genau diesen Commit wählen.
3. In [`k8s/apps/n8n-prod.yaml`](k8s/apps/n8n-prod.yaml) `targetRevision` auf den neuen Tag setzen und committen. Argo CD spielt die Version in die Produktion ein.

Für einen Rollback `targetRevision` wieder auf den alten Tag setzen. Jeden Klick, dieselben Schritte mit Befehlen, Prüfung, Regeln und die Gründe für diesen Weg beschreibt [`k8s/n8n/`: Freigabe nach Produktion](k8s/n8n/README.md#freigabe-nach-produktion).

### Prüfung bei jedem Push

GitHub Actions prüft jeden Push auf `main` und jeden Pull Request, beschrieben in [`.github/workflows/pruefen.yml`](.github/workflows/pruefen.yml). Das Ergebnis steht als Haken oder Kreuz neben dem Commit, die Einzelheiten unter „Actions“.

| Job | Prüft | Findet zum Beispiel |
| --- | --- | --- |
| Versionen in app/ und k8s/n8n/ | passt der Task Runner zu n8n, im lokalen Start und im Chart, nennen Dockerfile und `base-image.txt` dasselbe Image | Version nicht an allen Stellen in `app/` angehoben |
| Chart (staging), Chart (prod) | `helm lint` und `helm template` mit den Werten der Umgebung, dann `kubeconform` gegen die Schemas von Kubernetes, Gateway API und Sealed Secrets | fehlender Pflichtwert, Tippfehler in einem Feld |

Die Prüfung ändert nichts und hält nichts auf: Argo CD wartet nicht auf sie, ein fehlerhafter Commit auf `main` kann also trotzdem in Staging landen. Für die Produktion nur Commits mit grünem Haken taggen. Ob n8n wirklich startet, prüft sie nicht, das zeigt Staging.

Die Versionen lassen sich vor dem Push auch lokal prüfen, in Git Bash und mit [yq](https://github.com/mikefarah/yq):

```
bash .github/scripts/versionen-pruefen.sh
```

### Image bauen, testen und hochladen

Ändert sich auf `main` etwas in [`app/`](app/), baut [`.github/workflows/image.yml`](.github/workflows/image.yml) unser n8n-Image:

1. **Bauen** aus [`app/Dockerfile`](app/Dockerfile).
2. **Testen:** Das Image startet mit PostgreSQL und Task Runner aus [`app/docker-compose.yml`](app/docker-compose.yml). Geprüft wird, ob n8n bereit ist, ob die Version stimmt und ob sich beide Task Runner anmelden.
3. **Hochladen** nach GHCR, der Registry von GitHub, aber nur, wenn der Test bestanden ist. Pull Requests bauen und testen nur.
4. **Eintragen:** Ein Commit von `github-actions[bot]` schreibt das neue Image, den Task Runner und PostgreSQL in [`k8s/n8n/values.yaml`](k8s/n8n/values.yaml), genau die drei, die zusammen getestet wurden. Argo CD spielt ihn nach spätestens drei Minuten in Staging ein. Die Produktion ändert sich erst mit einer Freigabe.

Weil die Pipeline selbst auf `main` committet, vor der nächsten eigenen Änderung `git pull` ausführen. Für eine Freigabe taggt man diesen Commit oder einen späteren, erst er enthält das neue Image.

Das Image heißt `ghcr.io/freshesfaultier/cloud-services-n8n/n8n`, der Tag besteht aus der Version von n8n und dem Commit, etwa `3.5.5-0fd31ec`. Einen Tag `latest` gibt es absichtlich nicht. Tag und Digest des neuen Images stehen in der Übersicht des Laufs unter „Actions“.

Derselbe Test geht auch lokal, in Git Bash und mit Docker. Port 5678 muss frei sein, ein lokal gestartetes n8n also vorher stoppen. Dessen Daten bleiben erhalten, der Test nutzt eigene Container und Volumes und löscht sie am Ende:

```
docker build -t cloud-services-n8n/n8n:local app
bash .github/scripts/image-testen.sh
```

## Troubleshooting
