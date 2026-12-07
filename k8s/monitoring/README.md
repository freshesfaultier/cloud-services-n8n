# Monitoring

Metriken, Logs und Alarme für den ganzen Cluster. Prometheus sammelt Metriken, Loki speichert Logs, Grafana zeigt beides an. Eigene Alarmregeln melden, wenn auf einem Knoten der Platz knapp wird.

Alles kommt über Argo CD aus drei Applications in [`k8s/apps/`](../apps/):

| Application | Chart | Namespace | Inhalt |
| --- | --- | --- | --- |
| [`kube-prometheus-stack`](../apps/kube-prometheus-stack.yaml) | `kube-prometheus-stack` 94.3.0 | `monitoring` | Prometheus, Alertmanager, Grafana, node-exporter, kube-state-metrics, dazu die Dateien in diesem Ordner |
| [`loki`](../apps/loki.yaml) | `loki` 7.7.0 | `logging` | Loki 3.6.20, speichert die Logs |
| [`alloy`](../apps/alloy.yaml) | `alloy` 1.16.0 | `logging` | Grafana Alloy 1.22.0, sammelt die Logs aller Pods |

Die Werte stammen aus Lab 6. Dort lief der Stack ohne Argo CD und ohne eigene Platten. Was dabei schiefging, steht als Kommentar bei den betroffenen Werten.

| Datei hier | Inhalt |
| --- | --- |
| [`grafana-route.yaml`](grafana-route.yaml) | HTTPRoute: Grafana unter `grafana.10-32-6-31.sslip.io` am Gateway |
| [`grafana-admin-sealedsecret.yaml`](grafana-admin-sealedsecret.yaml) | Admin-Zugang für Grafana, verschlüsselt |
| [`node-disk-alerts.yaml`](node-disk-alerts.yaml) | eigene Alarmregeln für die Platten der Knoten |

## Aufbau

```mermaid
flowchart LR
  B[Browser] -->|grafana.10-32-6-31.sslip.io| GW[Gateway<br/>Traefik]
  GW --> G[Grafana]
  G -->|PromQL| P[Prometheus]
  G -->|LogQL| L[Loki]
  P -->|holt alle 30 s ab| NE[node-exporter<br/>auf jedem Knoten]
  P -->|holt ab| KSM[kube-state-metrics]
  P -->|holt ab| K[Kubelet, API-Server,<br/>CoreDNS, Operator]
  P -->|ausgelöste Alarme| AM[Alertmanager]
  API[Kubernetes-API<br/>Logs aller Pods] --> A[Alloy<br/>auf jedem Knoten]
  A -->|schickt| L
  P --- PV1[(PVC 10 GiB)]
  L --- PV2[(PVC 5 GiB)]
  G --- PV3[(PVC 1 GiB)]
```

| Teil | Aufgabe |
| --- | --- |
| Prometheus | holt alle 30 s die Metriken aller Ziele ab (Pull) und speichert sie 10 Tage. Wertet die Alarmregeln aus |
| node-exporter | Metriken jedes Knotens: CPU, RAM, Platten, Netz. Läuft als DaemonSet auf allen vier Knoten, auch auf dem Controller |
| kube-state-metrics | Zustand der Kubernetes-Objekte: Pods, Deployments, Neustarts, PVCs |
| Prometheus Operator | macht aus den Objekten `Prometheus`, `ServiceMonitor` und `PrometheusRule` die Konfiguration von Prometheus |
| Alertmanager | nimmt ausgelöste Alarme an. Empfänger ist noch `"null"`, er benachrichtigt also niemanden |
| Grafana | zeigt alles an. Datenquellen Prometheus, Alertmanager und Loki, dazu rund 25 mitgelieferte Dashboards |
| Loki | speichert die Logs 7 Tage. Ein einziger Prozess (`SingleBinary`) mit Dateisystem statt Objektspeicher |
| Alloy | läuft auf jedem Knoten und liest die Logs der Pods dieses Knotens über die Kubernetes-API, wie `kubectl logs`. Schickt sie an Loki (Push) und hängt die Labels `namespace`, `pod`, `container` und `node` an |

Es gibt nur **eine Grafana**, Loki ist dort als zweite Datenquelle eingetragen.

### Wie es in den Cluster kommt

`root` legt die drei Applications an, sobald ihre Dateien in `k8s/apps/` liegen. Ab da gilt: Änderung committen, Argo CD übernimmt sie.

- **Zwei Quellen in einer Application:** `kube-prometheus-stack` holt das Chart aus dem Helm-Repo und dazu diesen Ordner aus Git. Damit landen die CRDs des Operators und unsere `PrometheusRule` im selben Sync, und Argo CD legt CRDs immer zuerst an. Als eigene Application liefe die Regel womöglich vor den CRDs und scheiterte.
- **`ServerSideApply=true`:** Ein normales `kubectl apply` speichert die ganze Ressource zusätzlich als Annotation. Annotationen dürfen 256 KiB groß sein, die CRD `prometheuses` hat etwa 840 KiB. Beim Server-Side Apply rechnet der API-Server die Änderungen selbst aus und braucht diese Annotation nicht.
- **Sync-Waves:** Der Prometheus Operator schaut nur beim Start nach, welche CRDs es gibt, und schaltet ab, was fehlt. Große CRDs brauchen aber eine Weile, bis der API-Server sie bedienen kann (`Established`). Beim ersten Aufbau am 07.12. startete der Operator zu früh, und Prometheus kam nie. Deshalb tragen Operator, `Prometheus` und `Alertmanager` die Annotation `argocd.argoproj.io/sync-wave: "1"`. Alles andere ist Welle 0, auch die CRDs. Argo CD beginnt Welle 1 erst, wenn Welle 0 gesund ist.
- **`retry`:** Beim ersten Aufbau hängt vieles voneinander ab. Schlägt ein Sync fehl, versucht Argo CD es bis zu fünfmal erneut. Ohne `retry` wartet ein automatischer Sync nach einem Fehler bis zum nächsten Commit.
- **Finalizer:** Wird eine Application gelöscht, räumt Argo CD alle ihre Ressourcen ab, auch die Platten. Siehe Abbau.

## Speicher

Prometheus, Loki und Grafana schreiben auf eigene Cinder-Volumes. In Lab 6 lagen ihre Daten in `emptyDir` auf der RKE2-Platte des Knotens. Prometheus wuchs dort bis kurz vor die Eviction-Grenze, und dann hätte der Kubelet beliebige Pods dieses Knotens entfernt. Ist jetzt eine PVC voll, trifft das nur diese eine Anwendung.

| PVC | Größe | Inhalt |
| --- | --- | --- |
| Prometheus (`prometheus-kube-prometheus-stack-prometheus-db-…-0`) | 10 GiB | Metriken, 10 Tage oder höchstens 7 GiB |
| Loki (`storage-loki-0`) | 5 GiB | Logs, 7 Tage |
| Grafana (`kube-prometheus-stack-grafana`) | 1 GiB | Datenbank mit Benutzern und Einstellungen |

Jede PVC ist ein eigenes Cinder-Volume. Mit den 8 Volumes der Knoten sind damit 11 der 20 Volumes des Projekts belegt.

### StorageClass: `csi-cinder-delete`

Der Cluster hat zwei StorageClasses. Sie unterscheiden sich darin, was mit dem Volume passiert, wenn die PVC gelöscht wird:

| StorageClass | Volume nach dem Löschen der PVC |
| --- | --- |
| `csi-cinder-retain` (Standard) | bleibt in OpenStack liegen |
| `csi-cinder-delete` | wird gelöscht |

Wir nehmen für das Monitoring bewusst `csi-cinder-delete`:

- Nichts davon muss einen Abbau überleben. Metriken und Logs sind nach 10 bzw. 7 Tagen ohnehin weg. Dashboards, Datenquellen und das Passwort kommen aus Git.
- Ein Volume aus `csi-cinder-retain` hilft nach einem Neuaufbau nicht: Der neue Cluster legt für seine PVCs neue Volumes an und hängt die alten nicht von selbst ein. Sie lägen nur herum, belegten Quota (20 Volumes) und müssten von Hand gelöscht werden.
- Für die Datenbank von n8n kann `csi-cinder-retain` als Schutz vor versehentlichem Löschen sinnvoll sein. Den eigentlichen Schutz gibt dort erst ein Backup.

Prometheus und Loki laufen als StatefulSet, deren PVCs legt Kubernetes selbst an, nicht Argo CD. Solche PVCs bleiben stehen, wenn das StatefulSet gelöscht wird. Deshalb steht bei beiden `whenDeleted: Delete` (`persistentVolumeClaimRetentionPolicy`): Mit dem StatefulSet verschwindet auch die PVC und damit das Volume.

### Größen

**Prometheus:** `retention: 10d` und `retentionSize: 7GiB`, es gilt die Grenze, die zuerst erreicht ist.

- In Lab 6 wuchs Prometheus mit drei Knoten um etwa 15 MiB pro Stunde, also etwa 0,4 GiB am Tag, dazu etwa 0,3 GiB für WAL und Head (die Daten der letzten Stunden). Mit vier Knoten und mehr Anwendungen etwas mehr. 10 Tage sind damit etwa 4 bis 5 GiB. Im Normalfall greift also die Zeit, die Größe ist das Sicherheitsnetz.
- Warum 7 GiB auf 10 GiB: ext4 hält etwa 5 % für root zurück, und Prometheus läuft nicht als root. Die Compaction fasst kleine Blöcke zu großen zusammen und schreibt den neuen Block, bevor sie die alten löscht. Dafür braucht sie kurz zusätzlichen Platz.
- Prometheus rechnet Einheiten zur Basis 2, `7GiB` sind 7 × 1024³ Byte. Die Größe zählt Blöcke, WAL und Head mit.
- Alternative: `retentionPercentage` (ab Prometheus 3.11) begrenzt auf einen Anteil der Platte und passt sich an, wenn die Platte wächst. Eine feste Größe ist leichter nachzurechnen.

**Loki:** `retention_period: 168h`. Loki kennt nur eine Grenze nach Zeit, keine nach Größe. Deshalb ist die Platte großzügig bemessen. Logs speichert Loki komprimiert, erwartet sind deutlich unter 1 GiB für 7 Tage. Wird es doch knapp, meldet sich die mitgelieferte Regel `KubePersistentVolumeFillingUp`.

**Grafana:** 1 GiB ist die kleinste Größe in Cinder. Die Datenbank (SQLite) hat wenige MB.

Belegung der PVCs in Grafana unter *Explore* mit Prometheus:

```
kubelet_volume_stats_used_bytes / kubelet_volume_stats_capacity_bytes
```

## Zugang

### Grafana

<http://grafana.10-32-6-31.sslip.io>, Benutzer `admin`. Das Passwort steht im Passwort-Manager der Gruppe.

Der Weg dorthin ist derselbe wie für jeden Dienst, siehe [`k8s/traefik/`](../traefik/README.md#weg-einer-anfrage): Die HTTPRoute in [`grafana-route.yaml`](grafana-route.yaml) hängt sich an das Gateway `traefik-gateway`, Traefik schickt alle Anfragen mit diesem Hostnamen an den Service `kube-prometheus-stack-grafana`. Der Service ist `ClusterIP`, einen eigenen Load Balancer gibt es nicht. Ohne HTTPS geht das Passwort unverschlüsselt durchs Netz, das ändert sich mit TLS am Gateway.

Das Passwort kommt aus dem Secret `grafana-admin`. Das erzeugt der Sealed-Secrets-Controller aus [`grafana-admin-sealedsecret.yaml`](grafana-admin-sealedsecret.yaml). Ohne eigenes Secret würfelt das Chart bei jedem Rendern ein neues Passwort, und Argo CD sähe dauernd eine Abweichung.

**Wichtig:** Grafana übernimmt das Passwort aus dem Secret nur beim ersten Start, wenn die Datenbank noch leer ist. Danach steht es in der Datenbank auf der PVC. Ein neues SealedSecret ändert das Passwort also nicht. Zum Ändern siehe unten.

### Prometheus und Alertmanager

Ohne eigene Adresse, über Port-Forward, jeweils in einem eigenen Terminal:

```
kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090
kubectl -n monitoring port-forward svc/kube-prometheus-stack-alertmanager 9093
```

Dann <http://localhost:9090> (Ziele unter *Status → Target health*, Alarme unter *Alerts*) und <http://localhost:9093>.

## Passwort für Grafana anlegen oder ändern

1. Neues Passwort im Passwort-Manager erzeugen und speichern.
2. Im Wurzelordner des Repos, PowerShell, `kubeseal` wie in [`k8s/sealed-secrets/`](../sealed-secrets/README.md#kubeseal-installieren):

   ```
   $pw = Read-Host "Neues Passwort"
   kubectl create secret generic grafana-admin -n monitoring --from-literal=admin-user=admin --from-literal=admin-password=$pw --dry-run=client -o yaml | kubeseal --cert k8s/sealed-secrets/sealed-secrets-cert.pem -o yaml | Out-File -Encoding ascii k8s/monitoring/grafana-admin-sealedsecret.yaml
   Remove-Variable pw
   ```

   `Read-Host` hält das Passwort aus dem Befehlsverlauf heraus. `--dry-run=client` legt nichts im Cluster an, das Secret geht nur an `kubeseal`.
3. Committen und pushen. Bei einem neuen Cluster ist das alles.
4. Auf einem laufenden Cluster hat Grafana das alte Passwort in der Datenbank. Dort zusätzlich in Grafana unter *Profil → Change password* dasselbe neue Passwort setzen.

## Prüfen

```
kubectl -n argocd get applications
kubectl -n monitoring get pods
kubectl -n logging get pods -o wide
kubectl get pvc -A
kubectl -n monitoring get sealedsecret,secret grafana-admin
kubectl -n monitoring get httproute grafana
```

Erwartet:

- `kube-prometheus-stack`, `loki` und `alloy` sind `Synced` und `Healthy`.
- Alle Pods `Running`. Der Grafana-Pod hat `3/3` Container (Grafana und zwei Sidecars für Dashboards und Datenquellen), Prometheus läuft als `prometheus-kube-prometheus-stack-prometheus-0`. In `logging` ein Pod `loki-0` und auf jedem der vier Knoten ein Pod `alloy-…`.
- Drei PVCs `Bound`, StorageClass `csi-cinder-delete`.
- SealedSecret und Secret `grafana-admin` vorhanden.
- HTTPRoute mit dem Hostnamen `grafana.10-32-6-31.sslip.io`. `kubectl -n monitoring describe httproute grafana` zeigt `Accepted` und `ResolvedRefs` mit `True`.

In Grafana:

- *Explore* → Prometheus → `up`: alle Ziele mit Wert 1.
- *Explore* → Loki → `{namespace="argocd"}`: Logs von Argo CD.
- *Dashboards* → *Node Exporter / Nodes*: die vier Knoten mit ihren Namen.
- *Alerting → Alert rules*: die Gruppe `node-disk` mit unseren zwei Regeln.

Alarmregel testen, ohne eine Platte zu füllen: in *Explore* den Ausdruck aus [`node-disk-alerts.yaml`](node-disk-alerts.yaml) ohne `< 0.20` ausführen. Das zeigt den freien Anteil je Knoten.

## Eigene Alarme

| Alarm | Meldet | Handlung |
| --- | --- | --- |
| `NodeSystemDiskAlmostFull` | Systemplatte `/` eines Knotens unter 20 % frei, 5 Minuten lang | Belegung per SSH prüfen, Journal und apt-Cache leeren, siehe [`infra/`: Log-Flut auf dem Controller](../../infra/README.md#log-flut-auf-dem-controller) |
| `NodeDataDiskAlmostFull` | RKE2-Platte (`/var/lib/kubelet`) eines Knotens unter 20 % frei | DiskPressure prüfen, dauerhaft Worker oder Plattengröße in `infra/` erhöhen |

Die Systemplatte des Controllers wächst durch die AppArmor-Meldungen der Probes des kube-apiservers. Geschätzt pendelt sie sich bei etwa 60 % ein. Die Regel ist das Sicherheitsnetz, falls die Schätzung nicht stimmt. Die Eviction des Kubelets schaut nur auf die RKE2-Platte, nicht auf `/`.

Die Handlung steht in jeder Regel in der Annotation `action`. In `instance` steht der Knotenname. Dafür setzt ein `relabelings`-Eintrag beim node-exporter das Label auf den Namen des Knotens, auf dem der Pod läuft. Ohne ihn stünde dort die Pod-IP, denn der node-exporter läuft im Pod-Netz.

Neue Regeln: eine weitere `PrometheusRule` in diesen Ordner legen. Prometheus liest Regeln aus allen Namespaces (`ruleSelectorNilUsesHelmValues: false`), auch die von n8n.

Das Chart bringt außerdem viele fertige Regeln mit, etwa `KubePodCrashLooping` oder `KubePersistentVolumeFillingUp`.

## Konfiguration

Was von den Standardwerten der Charts abweicht und warum:

| Wert | Warum |
| --- | --- |
| `kubeControllerManager`, `kubeScheduler`, `kubeProxy`, `kubeEtcd` aus | RKE2 mit Cilium hat keinen kube-proxy, die anderen liefern Metriken nur auf `localhost`. Eingeschaltet gäbe es dauerhaft rote Ziele und Fehlalarme |
| `*SelectorNilUsesHelmValues: false` | Prometheus sammelt Regeln und ServiceMonitors aus allen Namespaces ein, nicht nur die des Charts |
| `prometheus-node-exporter.hostNetwork: false` | Port 9100 auf dem Knoten ist zwischen den Knoten nicht erreichbar (Security Group, Cilium), deshalb das Pod-Netz |
| `relabelings` beim node-exporter | Knotenname statt Pod-IP in `instance` |
| Grafana `resources` 400Mi/800Mi | Lab 6: Mit 200Mi/400Mi lief Grafana am Limit. Der Kernel verdrängte die Programmdateien aus dem Speicher, Grafana las sie ständig neu von der Platte (Thrashing), die Seite war offline |
| Grafana `startupProbe`, bis 5 min | Lab 6: Beim ersten Start speichert Grafana alle Dashboards und öffnet erst danach den Port. Das dauerte über 2,5 min, die Liveness-Probe startete den Container vorher immer wieder neu. Bis die Startup-Probe einmal klappt, sind Liveness und Readiness ausgesetzt |
| Grafana `deploymentStrategy: Recreate` | Die Platte hängt immer nur an einem Knoten. Bei `RollingUpdate` wartet der neue Pod auf einem anderen Worker ewig auf die Platte |
| `GF_PLUGINS_PREINSTALL_DISABLED` | Grafana lädt sonst beim Start Plugins aus dem Internet |
| Prometheus `resources` 512Mi/1Gi | Lab: 400Mi/800Mi bei 2 Tagen. Mit 10 Tagen liest Prometheus für lange Zeiträume mehr Blöcke ein, auch dieser Page Cache zählt zum Limit |
| Alertmanager ohne Platte | Er hält nur Stummschaltungen und den Stand der Benachrichtigungen, beides darf ein Neustart verlieren |
| Loki `deploymentMode: SingleBinary`, Caches, Gateway und MinIO aus | Das Chart ist auf einen verteilten Aufbau eingestellt. Für einen kleinen Cluster reicht ein Prozess |
| Sync-Wave 1 für Operator, `Prometheus` und `Alertmanager` | Der Operator startet erst, wenn alle CRDs `Established` sind, siehe „Wie es in den Cluster kommt“ |
| Alloy: nur Pods des eigenen Knotens (`selectors` mit `spec.nodeName`) | Ohne den Filter liest jeder Alloy-Pod die Logs aller Pods, mit vier Knoten also alles viermal |
| Alloy: Toleration für den Controller | Sonst fehlten die Logs von dessen Pods. Agenten je Knoten dürfen auf den Controller, wie node-exporter und Cilium, Anwendungen nicht |
| Alloy `resources` 128Mi/512Mi | Lab: 64Mi/200Mi. Am 07.12. lief ein Alloy-Pod beim ersten Start am Limit, brauchte 800m CPU für die Speicherbereinigung und antwortete nicht mehr auf die Probes. Beim Start liest Alloy alle Logs seines Knotens von vorn |

Bewusst beim Standard geblieben ist der Admission-Webhook des Operators. Er prüft jede `PrometheusRule` beim Anlegen, ein Fehler in einer Regel lässt also schon den Sync in Argo CD scheitern. Ein Job des Charts trägt nach der Installation das Zertifikat in den Webhook ein. Weil das Zertifikat nicht im Manifest steht, sieht Argo CD darin keine Abweichung.

Kosten an Ressourcen, gemessen am 07.12.: zusammen etwa 2 GiB RAM angefordert (Requests), davon 1,1 GiB in `monitoring` und 1 GiB in `logging`. Tatsächlich belegt waren etwa 1,4 GiB. Das meiste läuft auf den Workern, node-exporter und Alloy auch auf dem Controller.

## Dashboards

Grafana lädt Dashboards aus ConfigMaps mit dem Label `grafana_dashboard: "1"`, aus allen Namespaces. Ein Sidecar im Grafana-Pod beobachtet sie. Eigene Dashboards gehören deshalb als JSON in eine ConfigMap in Git, nicht nur in die Oberfläche. In der Oberfläche gebaute Dashboards überleben zwar einen Neustart (PVC), aber keinen Neuaufbau.

Geplant: ein Dashboard für n8n aus Nutzersicht (Ausführungen, Fehler, Antwortzeit) und eines aus Plattformsicht (CPU, RAM, Speicher, Neustarts), sobald n8n läuft.

## Abbau

Vor einem `terraform destroy` in `infra/` müssen die Volumes weg. Sie gehören nicht zum Terraform-State. Nach dem Abbau des Clusters gibt es niemanden mehr, der sie löscht, sie blieben in OpenStack liegen.

Die drei Applications haben dafür den Finalizer: Wird eine Application gelöscht, löscht Argo CD ihre Ressourcen. Mit den StatefulSets verschwinden die PVCs, mit den PVCs die Volumes (`csi-cinder-delete`). Vorher `root` löschen, sonst legt `root` die Applications gleich wieder an:

```
kubectl -n argocd delete application root
kubectl -n argocd delete application kube-prometheus-stack loki alloy
kubectl get pvc -A
kubectl get pv
```

Beide Listen sollen keine Einträge aus `monitoring` und `logging` mehr zeigen. In OpenStack prüfen, dass kein Volume `pvc-…` übrig ist:

```
openstack volume list
```

Mit `kube-prometheus-stack` löscht Argo CD auch die CRDs des Operators und damit alle `PrometheusRule`s und `ServiceMonitor`s im Cluster, auch die anderer Anwendungen. Sie stehen alle in Git und kommen beim nächsten Aufbau zurück.

## Troubleshooting

| Problem | Ursache und Lösung |
| --- | --- |
| Sync scheitert mit `metadata.annotations: Too long` | `ServerSideApply=true` fehlt in den `syncOptions` |
| Grafana-Pod hängt in `CreateContainerConfigError` | Das Secret `grafana-admin` fehlt. `kubectl -n monitoring describe sealedsecret grafana-admin`: „no key could decrypt secret“ heißt, der Schlüssel des Controllers wurde nach dem Neuaufbau nicht zurückgespielt, siehe [`k8s/sealed-secrets/`](../sealed-secrets/README.md#nach-einem-neuaufbau-schlüssel-zurückspielen) |
| Login mit dem Passwort aus dem Passwort-Manager klappt nicht | Grafana hat ein älteres Passwort in der Datenbank, siehe „Passwort ändern“. Zurücksetzen: `kubectl -n monitoring exec deploy/kube-prometheus-stack-grafana -c grafana -- grafana cli admin reset-admin-password <neues Passwort>` |
| PVC bleibt `Pending` | Mit `WaitForFirstConsumer` legt Cinder das Volume erst an, wenn der Pod einem Knoten zugeteilt ist. Ist der Pod auch `Pending`: `kubectl describe pvc <name>`. Steht dort etwas von Quota, sind die 20 Volumes des Projekts belegt |
| Neuer Grafana-Pod hängt mit `Multi-Attach error` | Die Platte hängt noch an einem anderen Knoten, meist weil dessen Worker ausgefallen ist. Kubernetes hängt sie erst um, wenn der alte Pod sicher weg ist. Ist die VM sicher tot und dauert es zu lange: `kubectl delete node <name>` |
| `grafana.10-32-6-31.sslip.io` nicht erreichbar | `kubectl -n monitoring describe httproute grafana`, siehe auch das Troubleshooting in [`k8s/traefik/`](../traefik/README.md#troubleshooting) |
| Keine Logs in Loki | `kubectl -n logging logs <alloy-pod> -c alloy` für den Alloy-Pod auf dem Knoten des fehlenden Pods. Die Oberfläche von Alloy zeigt die Komponenten und ihre Ziele: `kubectl -n logging port-forward <alloy-pod> 12345`, dann <http://localhost:12345> |
| Alloy meldet nach einem Neustart `entry too far behind` | Normal. Alloy liest die Logs seines Knotens von vorn, Loki nimmt Zeilen nicht mehr an, die mehr als etwa eine Stunde hinter der neuesten Zeile ihres Streams liegen. Die Meldungen hören auf, sobald Alloy aufgeholt hat |
| Kein Prometheus-Pod, Operator meldet `resource "prometheuses" … not installed in the cluster` | Der Operator ist vor den CRDs gestartet. Die Sync-Waves sollen das verhindern. Abhilfe: `kubectl -n monitoring rollout restart deployment kube-prometheus-stack-operator` |
| Grafana startet immer wieder neu | Mehr als 5 Minuten für den ersten Start? `kubectl -n monitoring describe pod -l app.kubernetes.io/name=grafana` zeigt, welche Probe scheitert. Liegt der Speicher am Limit, siehe Thrashing in der Konfiguration |
