# Argo CD

Argo CD deployt unsere Anwendungen nach dem GitOps-Prinzip. Der Sollzustand steht in diesem Repo. Argo CD läuft im Cluster, vergleicht laufend Git mit dem Cluster und gleicht Abweichungen an.

| Datei | Inhalt |
| ----- | ------ |
| [`../bootstrap/argocd.yaml`](../bootstrap/argocd.yaml) | HelmChart-Ressource: Chart `argo/argo-cd`, Version und unsere Werte |
| [`../bootstrap/argocd-apps.yaml`](../bootstrap/argocd-apps.yaml) | HelmChart-Ressource: Chart `argo/argocd-apps` mit der Root-Application |
| [`../apps/`](../apps/) | die Applications, die `root` anlegt |

## Warum Argo CD

Der Cluster ist nur im NetLab oder über das NetLab-VPN erreichbar. Eine Pipeline in GitHub Actions läuft im Internet und kommt nicht an den API-Server, ein `kubectl apply` aus der Pipeline (Push-Modell) geht also nicht. Argo CD sitzt im Cluster und holt sich den Sollzustand selbst aus Git (Pull-Modell). Es braucht nur ausgehenden Zugang zu GitHub und den Registries, und die kubeconfig muss nicht als Secret zu GitHub.

Flux CD arbeitet ebenfalls nach dem Pull-Modell. Argo CD zeigt den Sync-Status aber in einer Weboberfläche, und das Lab verlangt es.

## Voraussetzungen

- NetLab oder NetLab-VPN
- laufender Cluster und eine kubeconfig, siehe [`infra/README.md`](../../infra/README.md#kubeconfig)
- kubectl

## Installation

**Automatisch beim Bau des Clusters.** `terraform apply` in `infra/` übergibt alle Dateien aus [`k8s/bootstrap/`](../bootstrap/) an das RKE2-Modul (`manifests_folder` in `infra/main.tf`). Das Modul legt sie per cloud-init auf dem Controller ab, und RKE2 wendet sie beim Start an. [`argocd.yaml`](../bootstrap/argocd.yaml) ist eine `HelmChart`-Ressource. Der Helm-Controller von RKE2 startet dafür in `kube-system` einen Job `helm-install-argocd`, der das Chart in den Namespace `argocd` installiert. Helm auf dem eigenen Rechner braucht man dafür nicht.

Der Job wartet, bis ein Worker `Ready` ist, denn der Controller nimmt keine Anwendungen. Einige Minuten nach `apply`, mit gesetzter `KUBECONFIG`:

```
kubectl -n kube-system get helmchart argocd
kubectl -n argocd get pods
```

Alle Pods sind `Running`. `argocd-redis-secret-init` steht auf `Completed`, das ist ein einmaliger Job, der das Redis-Passwort erzeugt.

Die Chart-Version ist gepinnt, damit jede Installation gleich aussieht.

**Auf einem laufenden Cluster** ohne Argo CD, etwa einem, der vor dem 04.12.2026 gebaut wurde, im Wurzelordner des Repos:

```
kubectl apply -f k8s/bootstrap/argocd.yaml
```

## App of Apps

Applications legen wir nicht von Hand in der Oberfläche an, sondern als Datei in Git. Eine einzige Application, `root`, beobachtet den Ordner [`k8s/apps/`](../apps/). Jede Datei dort beschreibt wieder eine Application, und `root` legt sie in Argo CD an. Eine neue Anwendung kommt also per Commit in den Cluster.

`root` selbst kommt aus [`k8s/bootstrap/argocd-apps.yaml`](../bootstrap/argocd-apps.yaml), einer `HelmChart`-Ressource für das Chart `argo/argocd-apps`. Sie wird wie Argo CD beim Bau des Clusters installiert. Beim ersten Start gibt es den Ressourcentyp `Application` erst, wenn Argo CD installiert ist. Bis dahin scheitert der Job `helm-install-argocd-apps`, und der Helm-Controller startet ihn neu, bis es klappt. Neustarts dieses Jobs nach einem Neuaufbau sind also normal.

`root` synchronisiert automatisch, mit `prune` und `selfHeal`:

- neue oder geänderte Dateien in `k8s/apps/` übernimmt Argo CD selbst, nach spätestens drei Minuten
- eine gelöschte Datei entfernt die Application
- Änderungen an den Applications am Git vorbei dreht Argo CD zurück

Prüfen:

```
kubectl -n argocd get applications
```

Auf einem laufenden Cluster, der vor dem 04.12.2026 gebaut wurde: `kubectl apply -f k8s/bootstrap/argocd-apps.yaml`

## Oberfläche

Argo CD hat keine öffentliche Adresse. Der Zugang läuft über einen Tunnel durch den API-Server, der nur auf dem eigenen Rechner gilt. Das Fenster bleibt dabei belegt, also ein eigenes Terminal nehmen:

```
kubectl port-forward service/argocd-server -n argocd 8080:443
```

Dann <https://localhost:8080> öffnen. Der Browser warnt vor dem Zertifikat, weil Argo CD sich selbst eines ausgestellt hat. Das ist hier in Ordnung, der Verkehr läuft ohnehin durch den kubectl-Tunnel.

Login mit `admin`. Das Passwort liegt im Passwort-Manager der Gruppe.

## Nach einer neuen Installation: Passwort setzen

Argo CD erzeugt beim Install ein zufälliges Passwort und legt es im Secret `argocd-initial-admin-secret` ab. Kubernetes speichert Secrets nur Base64-kodiert, nicht verschlüsselt. Jede Person mit Zugriff auf den Namespace kann es lesen.

Passwort auslesen, in PowerShell (`base64 -d` gibt es dort nicht):

```
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}")))
```

In bash:

```
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo
```

Dann in dieser Reihenfolge:

1. In der Oberfläche unter **User Info** → **UPDATE PASSWORD** ein neues Passwort setzen und im Passwort-Manager der Gruppe ablegen
2. Erst danach das Secret löschen:
   ```
   kubectl -n argocd delete secret argocd-initial-admin-secret
   ```

## Konfiguration

| Wert                        | Warum                                                                                          |
| --------------------------- | ---------------------------------------------------------------------------------------------- |
| `dex.enabled: false`        | Dex ist für SSO, etwa Login mit GitHub. Wir nutzen den lokalen `admin` und sparen RAM.         |
| `notifications.enabled: false` | Benachrichtigungen an Slack oder Mail nutzen wir nicht.                                     |
| `server.service.type: ClusterIP` | Erreichbar nur im Cluster und per Port-Forward. `LoadBalancer` würde in OpenStack einen Octavia-LB mit Floating IP anlegen. Ein Zugang über Ingress kommt in Frage, sobald der Cluster einen Ingress-Controller hat. Das RKE2-Modul schaltet die mitgelieferten ab. |

Die Werte stehen in [`k8s/bootstrap/argocd.yaml`](../bootstrap/argocd.yaml) unter `valuesContent`. Werte ändern oder Chart-Version anheben: Datei ändern, committen und auf dem laufenden Cluster anwenden. Der Helm-Controller führt dann ein `helm upgrade` aus:

```
kubectl apply -f k8s/bootstrap/argocd.yaml
```

Neue Chart-Versionen zeigt `helm search repo argo/argo-cd --versions`, dafür braucht man Helm und einmalig `helm repo add argo https://argoproj.github.io/argo-helm`.

Ein Cluster, der neu gebaut wird, bekommt die Datei per cloud-init. Auf bestehenden Knoten ignoriert das Modul Änderungen an cloud-init (seit `0919e3a`), eine Änderung hier ersetzt also keine VM. Bis zum 04.12.2026 haben wir Argo CD per `helm install` von Hand installiert.

## Teardown

Zuerst die Applications in Argo CD löschen. Vor einem Neuaufbau nicht über Git, sonst fehlen sie danach, sondern mit `kubectl`: erst `root`, damit es die anderen nicht wieder anlegt, dann die einzelnen, etwa `kubectl -n argocd delete application traefik`. Argo CD räumt dann deren Ressourcen ab, wenn die Application den Finalizer `resources-finalizer.argocd.argoproj.io` hat. `root` hat bewusst keinen: Wird `root` gelöscht, bleiben die einzelnen Applications stehen. PVCs, die ein StatefulSet selbst angelegt hat, bleiben dabei stehen. Die Standard-StorageClass `csi-cinder-retain` lässt deren Volumes in OpenStack auch nach dem Löschen der PVC liegen. Solche Volumes vorher auf `Delete` umstellen, siehe Troubleshooting.

Dann Argo CD selbst entfernen. Beim Löschen der `HelmChart`-Ressource startet der Helm-Controller einen Job `helm-delete-argocd`, der das Chart deinstalliert:

```
kubectl delete -f k8s/bootstrap/argocd.yaml
kubectl delete namespace argocd
```

Die CRDs (`applications`, `applicationsets` und `appprojects` in `argoproj.io`) lässt das Chart beim Uninstall bewusst stehen, damit keine Applications versehentlich verschwinden. Für einen vollständigen Abbau:

```
kubectl delete crd applications.argoproj.io applicationsets.argoproj.io appprojects.argoproj.io
```

Argo CD selbst legt weder Volumes noch Load Balancer an. Vor einem `terraform destroy` ist der Uninstall deshalb nicht nötig, das Löschen der Applications schon.

## Troubleshooting

| Problem                                          | Lösung                                                                                       |
| ------------------------------------------------ | -------------------------------------------------------------------------------------------- |
| Argo CD fehlt nach dem Neuaufbau | `kubectl -n kube-system get helmchart argocd` und `kubectl -n kube-system logs job/helm-install-argocd`. Steht der Job auf `Pending`, ist noch kein Worker `Ready`. |
| `base64` in PowerShell unbekannt                 | PowerShell-Befehl aus „Passwort setzen“ nehmen                                               |
| Port-Forward: `address already in use`           | Port 8080 ist belegt, anderen Port nehmen, z. B. `8081:443` und <https://localhost:8081>     |
| Rollback in der Oberfläche nicht möglich         | Argo CD erlaubt kein Rollback, solange automatischer Sync an ist. Sauberer ist ohnehin `git revert`. |
| Volume bleibt nach dem Löschen in OpenStack liegen | Vor dem Löschen der PVC die Reclaim-Policy umstellen. In PowerShell 5.1 brauchen die Anführungszeichen Backslashes: `kubectl patch pv <name> -p '{\"spec\":{\"persistentVolumeReclaimPolicy\":\"Delete\"}}'`, in bash ohne Backslashes. |
