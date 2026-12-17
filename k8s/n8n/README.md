# n8n

Unser eigenes Helm-Chart für n8n und seine Datenbank PostgreSQL. Argo CD rendert es und bringt es in den Cluster, für Staging über [`k8s/apps/n8n-staging.yaml`](../apps/n8n-staging.yaml) in den Namespace `n8n-staging`, für die Produktion über [`k8s/apps/n8n-prod.yaml`](../apps/n8n-prod.yaml) in den Namespace `n8n-prod`.

**Staging:** <http://n8n-staging.10-32-6-31.sslip.io>, nur im NetLab oder über das VPN erreichbar. Läuft seit 10.12.2026 mit n8n 3.5.5 im Regular-Modus. Folgt `main`, jeder Commit ist nach spätestens drei Minuten im Cluster.

**Produktion:** <http://n8n.10-32-6-31.sslip.io>, ebenfalls nur im NetLab oder über das VPN. Folgt einem Git-Tag statt `main`, siehe [Freigabe nach Produktion](#freigabe-nach-produktion).

## Überblick

```
Browser
  │  http://n8n-staging.10-32-6-31.sslip.io
  ▼
Traefik (k8s/traefik/) ── HTTPRoute n8n
  │
  ▼
Service n8n :5678 (ClusterIP)
  │
  ▼
Pod n8n ─────────────────────────────────────────┐
│  Container n8n           Editor, Webhooks,      │
│                          Ausführung, Task Broker │
│        ▲ 127.0.0.1:5679                         │
│  Container task-runner   führt Code-Nodes aus   │
└─────────────────────────────────────────────────┘
  │  postgres:5432
  ▼
Service postgres (headless)
  │
  ▼
Pod postgres-0 (StatefulSet) ── PVC data-postgres-0, 2 GiB, Cinder
```

Alles, was bleiben muss, liegt in PostgreSQL: Workflows, Zugangsdaten (verschlüsselt mit dem Encryption Key), der Verlauf der Ausführungen und Dateien aus Workflows. n8n selbst hat keine eigene Platte.

## Aufbau

| Datei | Inhalt |
| ----- | ------ |
| [`Chart.yaml`](Chart.yaml) | Name und Version des Charts, `appVersion` ist die Version von n8n |
| [`values.yaml`](values.yaml) | Werte für alle Umgebungen: Images, Größen, Ressourcen, Name des Owners |
| [`values-staging.yaml`](values-staging.yaml) | was nur für Staging gilt: URL und die versiegelten Secrets |
| [`values-prod.yaml`](values-prod.yaml) | dasselbe für die Produktion, wirkt erst mit dem nächsten Tag |
| [`templates/n8n-deployment.yaml`](templates/n8n-deployment.yaml) | n8n mit dem Task Runner als zweitem Container |
| [`templates/n8n-configmap.yaml`](templates/n8n-configmap.yaml) | Einstellungen von n8n als Umgebungsvariablen, ohne Geheimnisse |
| [`templates/n8n-sealedsecret.yaml`](templates/n8n-sealedsecret.yaml) | Encryption Key, Runner-Token, Adresse und Passwort-Hash des Owners |
| [`templates/n8n-service.yaml`](templates/n8n-service.yaml) | Adresse `n8n:5678` im Namespace |
| [`templates/n8n-httproute.yaml`](templates/n8n-httproute.yaml) | Anbindung an das Gateway von Traefik |
| [`templates/postgres-statefulset.yaml`](templates/postgres-statefulset.yaml) | PostgreSQL mit eigener Platte |
| [`templates/postgres-service.yaml`](templates/postgres-service.yaml) | Adresse `postgres:5432` im Namespace |
| [`templates/postgres-sealedsecret.yaml`](templates/postgres-sealedsecret.yaml) | Passwort der Datenbank |
| [`templates/_helpers.tpl`](templates/_helpers.tpl) | gemeinsame Labels |

Jede Vorlage erklärt in Kommentaren, warum sie so ist.

**Wie Helm hier arbeitet:** Die Dateien unter `templates/` sind Vorlagen für Kubernetes-Objekte mit Platzhaltern wie `{{ .Values.postgres.storage.size }}`. Helm setzt dort die Werte ein, erst aus `values.yaml`, dann aus der Datei der Umgebung, die bei gleichen Schlüsseln gewinnt. Argo CD macht genau das (`helm template`) und wendet das Ergebnis an. Ein `helm install` gibt es dabei nicht, `helm list` zeigt deshalb nichts.

Lokal ansehen, was herauskommt, im Repo-Ordner:

```
helm template n8n k8s/n8n -n n8n-staging -f k8s/n8n/values-staging.yaml
```

Fehlt ein Pflichtwert, etwa ein versiegeltes Secret, bricht das Rendern mit einer Meldung ab, welcher.

## Entscheidungen

### n8n

| Entscheidung | Warum | Alternative |
| --- | --- | --- |
| Deployment mit einem Pod, Strategie `Recreate` | Im Regular-Modus darf nur ein n8n auf die Datenbank zugreifen. Bei einem RollingUpdate liefen kurz zwei, beide würden Schedule-Trigger auslösen. Preis: bei jedem Update etwa eine Minute Pause | Queue-Modus mit Redis und Worker-Pods, später |
| Image `n8nio/n8n:3.5.5`, Tag und Digest | die Version hinter `stable` und `latest` am 10.12., auch die des offiziellen Charts | offizielles Chart von n8n, wir wollten jede Zeile erklären können |
| Task Runner als Sidecar (`N8N_RUNNERS_MODE=external`) | Seit n8n 3.0 ist der interne Modus abgekündigt. Dort läuft Code aus Code-Nodes als Kindprozess von n8n, und was aus der Sandbox ausbricht, kommt an den Encryption Key und alle Zugangsdaten. Der Sidecar ist ein eigener Container | interner Modus |
| Runner gehärtet: `-distroless`, uid 65532, Dateisystem nur lesbar | nach der Anleitung von n8n: keine Shell, kein Paketmanager, kein root | Standard-Image des Runners |
| keine PVC für n8n, `N8N_DEFAULT_BINARY_DATA_MODE=database` | Dateien aus Workflows lägen sonst unter `~/.n8n/storage`, bei uns ein `emptyDir`, nach jedem Neustart leer. In PostgreSQL ist alles an einem Ort, den man sichern muss. Grenze: 512 MiB je Datei | PVC für `/home/node/.n8n` |
| Probes über HTTP: `/healthz`, `/healthz/readiness` | Readiness meldet erst bereit, wenn Datenbank und Migrationen fertig sind. Die Startup-Probe gibt dem ersten Start bis zu 5 min | Exec-Probes, siehe PostgreSQL |
| Prüfsummen von ConfigMap und Secret im Pod | Umgebungsvariablen liest ein Container nur beim Start. Ändert sich eine Einstellung, ändert sich die Prüfsumme, und Kubernetes startet n8n neu | von Hand neu starten |
| Owner aus Umgebungsvariablen (`N8N_INSTANCE_OWNER_MANAGED_BY_ENV`) | n8n setzt bei jedem Start Name, Adresse und Passwort neu. Nach jedem Neustart und Neuaufbau gilt dasselbe Passwort, und niemand kann sich vorher im Browser zum Owner machen. Preis: die Felder sind in der Oberfläche gesperrt | Owner im Browser anlegen |
| `N8N_SECURE_COOKIE=false` | ohne HTTPS schickt der Browser ein Cookie mit der Markierung „nur HTTPS“ nicht zurück, die Anmeldung scheitert. Wieder `true`, sobald TLS läuft | TLS am Gateway, später |
| `N8N_PROXY_HOPS=1` | n8n vertraut dem Header `X-Forwarded-For` von Traefik. Die echte IP der Besucher steht dort trotzdem nicht, Octavia und der NodePort ersetzen sie vorher | |
| `N8N_DIAGNOSTICS_ENABLED=false` | keine anonyme Telemetrie an n8n | |

### PostgreSQL

| Entscheidung | Warum | Alternative |
| --- | --- | --- |
| StatefulSet mit einer Instanz | fester Pod-Name `postgres-0`, eigene PVC, die nach jedem Neustart wieder an denselben Pod geht, nie zwei Instanzen gleichzeitig auf einer Platte | Mehrere Instanzen mit Replikation bräuchten einen Operator wie CloudNativePG |
| offizielles Image `postgres:18.7-trixie`, Tag und Digest | 18 statt 19, weil 19.0 Ende November 2026 erst erschienen ist. 18 hat Updates bis November 2030 | Bitnami-Chart, wollten wir nicht. Alpine-Image, sortiert Text teils anders |
| Benutzer und Datenbank `n8n` über `POSTGRES_USER` und `POSTGRES_DB` | das Image legt beides beim ersten Start an, n8n legt die Tabellen selbst an | eigener Benutzer ohne Admin-Rechte per Init-Skript, bringt wenig, weil die Instanz nur n8n dient |
| Headless Service `postgres` | gibt dem StatefulSet seine Pod-Namen und n8n die Adresse | zusätzlich ein Service mit virtueller IP, bei einer Instanz unnötig |
| Probes über TCP auf Port 5432 | jede Exec-Probe schreibt AppArmor-Meldungen ins Kernel-Log des Knotens, siehe [`infra/`: Log-Flut](../../infra/README.md#log-flut-auf-dem-controller). Schwäche: Während PostgreSQL noch startet oder hängt, ist der Port schon offen, und die Probe meldet bereit | `pg_isready` als Exec-Probe |
| Platte unter `/var/lib/postgresql`, 2 GiB, `csi-cinder-delete` | ab PostgreSQL 18 liegen die Daten in `18/docker` darunter, `lost+found` stört nicht, ein Upgrade auf 19 legt sich daneben. Zum Löschen siehe „Daten und Abbau“ | `csi-cinder-retain` |

### Für beide

- **Pod Security `restricted`:** Die Application setzt das Label am Namespace. Kubernetes weist dann jeden Pod ab, der als root laufen oder zusätzliche Rechte will. n8n läuft als uid 1000, der Runner als 65532, PostgreSQL als 999, alle ohne Linux-Capabilities.
- **Secrets als SealedSecret:** verschlüsselt im öffentlichen Repo, siehe „Secrets“.
- **Images ohne Harbor-Prefix:** Die Knoten ziehen Docker-Hub-Images selbst über den Harbor-Mirror des Fachbereichs (`registries` in [`infra/main.tf`](../../infra/main.tf)).

Ressourcen, angefordert und höchstens: n8n 200m und 512 MiB bis 1 GiB, Runner 100m und 128 MiB bis 512 MiB, PostgreSQL 100m und 256 MiB bis 512 MiB. Das gilt je Umgebung. Jede hat eine eigene PVC, also ein eigenes Cinder-Volume. Mit Staging, Produktion, Monitoring und den Platten der Knoten sind 13 der 20 Volumes des Projekts belegt.

## Deploy

Nichts von Hand: `root` legt die Applications `n8n-staging` und `n8n-prod` aus [`k8s/apps/`](../apps/) an. Argo CD erzeugt für jede den Namespace und synchronisiert in zwei Wellen:

1. **Welle -1:** die SealedSecrets `postgres` und `n8n`. Argo CD wartet, bis der Controller daraus die Secrets gemacht hat.
2. **Welle 0:** alles andere. Cinder legt das Volume an, sobald `postgres-0` einem Worker zugeteilt ist. PostgreSQL richtet die Datenbank in etwa 15 s ein. n8n und PostgreSQL starten gleichzeitig, n8n kann deshalb ein, zwei Mal neu starten, bis die Datenbank bereit ist. Beim ersten Start legt n8n seine Tabellen und den Owner an. Am 10.12. war n8n etwa 2 min nach PostgreSQL bereit.

Voraussetzungen nach einem Neuaufbau:

- Der Schlüssel von Sealed Secrets ist zurückgespielt ([`k8s/sealed-secrets/`](../sealed-secrets/README.md#nach-einem-neuaufbau-schlüssel-zurückspielen)). Sonst fehlen die Secrets, und nichts startet.
- Die Übergangslösung [`k8s/apparmor-signals/`](../apparmor-signals/README.md) läuft. Ohne sie bleibt PostgreSQL auf Ubuntu 26.04 beim Start hängen.

## Zugang

Anmelden unter <http://n8n-staging.10-32-6-31.sslip.io> als Owner („Gruppe 8 Admin“). Adresse und Passwort stehen im Passwort-Manager der Gruppe, Eintrag „n8n Owner Staging“. Für die Produktion unter <http://n8n.10-32-6-31.sslip.io> gilt der Eintrag „n8n Owner Prod“.

Es gibt keinen Mailserver (SMTP). Deshalb:

- Passwort zurücksetzen per Mail geht nicht. Das Owner-Passwort kommt ohnehin aus Git, siehe „Secrets“.
- Weitere Konten per Einladung: Unter Instance settings > Users zeigt n8n einen Einladungs-Link, den man selbst verschickt.

## Prüfen

```
kubectl -n argocd get application n8n-staging
kubectl -n n8n-staging get pods,pvc
kubectl -n n8n-staging logs deploy/n8n -c n8n --tail=30
kubectl -n n8n-staging logs deploy/n8n -c task-runner --tail=10
```

Erwartet:

- Application `Synced` und `Healthy`.
- Pod `n8n-…` mit `2/2 Running`, `postgres-0` mit `1/1 Running`, PVC `data-postgres-0` mit `Bound`.
- Im Log von n8n: `Owner was set up successfully`, `n8n Task Broker ready on 127.0.0.1, port 5679`, zwei Zeilen `Registered runner` (JavaScript und Python) und `Editor is now accessible via`.

Von außen, in PowerShell:

```
Invoke-WebRequest -UseBasicParsing http://n8n-staging.10-32-6-31.sslip.io/healthz/readiness | Select-Object StatusCode
```

Erwartet: `200`. Die Metriken für Prometheus liegen unter `/metrics`.

In die Datenbank schauen:

```
kubectl -n n8n-staging exec -it postgres-0 -- psql -U n8n -d n8n
```

Im Container braucht `psql` kein Passwort, das Image vertraut Verbindungen über den lokalen Socket.

## Konfiguration ändern

Alles über Git: Wert in `values.yaml` oder `values-staging.yaml` ändern, `helm template` wie oben prüfen, committen. Argo CD synchronisiert Staging nach spätestens drei Minuten, n8n startet über die Prüfsumme neu.

**Neue Version von n8n:** `n8n.image` und `n8n.runners.image` immer gemeinsam auf dieselbe Version heben, jeweils Tag und Digest, dazu `appVersion` in `Chart.yaml` und die Images in [`app/`](../../app/README.md#was-hier-wie-im-cluster-ist-und-was-nicht). Ob alle Stellen zusammenpassen, [prüft GitHub nach dem Push](../../README.md#prüfung-bei-jedem-push). Den Digest liefert Docker Hub, etwa:

```
(Invoke-RestMethod https://hub.docker.com/v2/repositories/n8nio/n8n/tags/3.5.5).digest
(Invoke-RestMethod https://hub.docker.com/v2/repositories/n8nio/runners/tags/3.5.5-distroless).digest
```

Vorher die Release Notes von n8n lesen. Migrationen der Datenbank lassen sich nicht zurückdrehen, vor größeren Sprüngen also erst sichern.

## Freigabe nach Produktion

Seit 15.12.2026 läuft n8n in zwei Umgebungen aus demselben Chart: Staging zum Testen, Produktion für den Betrieb. Die Produktion bekommt nur Stände, die vorher in Staging liefen. Jede Freigabe ist ein Git-Tag (`n8n-v1`, `n8n-v2`, …), also eine feste Version des Repos.

### Was wir eingeführt haben

| | Staging | Produktion |
| --- | --- | --- |
| Application | [`k8s/apps/n8n-staging.yaml`](../apps/n8n-staging.yaml) | [`k8s/apps/n8n-prod.yaml`](../apps/n8n-prod.yaml) |
| Namespace | `n8n-staging` | `n8n-prod` |
| Adresse | <http://n8n-staging.10-32-6-31.sslip.io> | <http://n8n.10-32-6-31.sslip.io> |
| Werte | `values.yaml` und `values-staging.yaml` | `values.yaml` und `values-prod.yaml` |
| folgt | dem Branch `main` | einem Git-Tag, seit 15.12.2026 `n8n-v1` |
| neuer Stand kommt | mit jedem Commit auf `main`, nach spätestens drei Minuten | nur mit einem neuen Tag und einer neuen `targetRevision` |
| Sync | automatisch mit `prune` und `selfHeal` | ebenso |
| Datenbank | eigene PostgreSQL mit eigener Platte | eigene PostgreSQL, getrennt von Staging |
| Zugang in Bitwarden | „n8n Owner Staging“ | „n8n Owner Prod“ |

Beide Umgebungen laufen im selben Cluster auf denselben Workern. Was in Staging läuft, läuft also unter denselben Bedingungen wie später in der Produktion.

### So funktioniert es

```mermaid
flowchart LR
  subgraph GH["GitHub: cloud-services-n8n"]
    MAIN["Branch main<br/>neuester Stand"]
    TAG["Tag n8n-v1<br/>freigegebener Stand"]
  end
  subgraph ARGO["Argo CD im Cluster"]
    ROOT["root<br/>liest k8s/apps/ von main"]
    STG["Application n8n-staging<br/>targetRevision: main"]
    PRD["Application n8n-prod<br/>targetRevision: n8n-v1"]
  end
  MAIN -->|k8s/apps/| ROOT
  ROOT --> STG
  ROOT --> PRD
  MAIN -->|Chart und values-staging.yaml| STG
  TAG -->|Chart und values-prod.yaml| PRD
  STG --> NS1["Namespace n8n-staging"]
  PRD --> NS2["Namespace n8n-prod"]
```

Drei Dinge greifen ineinander:

1. **`root` liest die Applications von `main`.** Beide Dateien in `k8s/apps/` kommen also immer vom neuesten Stand, auch die Zeile `targetRevision` der Produktion.
2. **`n8n-staging` holt das Chart von `main`.** Jeder Commit, der `k8s/n8n/` ändert, landet nach spätestens drei Minuten in Staging.
3. **`n8n-prod` holt das Chart vom Tag.** Ein Tag zeigt fest auf einen Commit. Neue Commits auf `main` ändern die Produktion deshalb nicht, egal was sie im Chart oder in `values-prod.yaml` ändern.

Auf der Zeitachse der Commits sieht das so aus. Staging steht immer auf dem neuesten Commit, die Produktion auf dem letzten Tag:

```mermaid
gitGraph
  commit id: "83dd414"
  commit id: "e5c67be" tag: "n8n-v1"
  commit id: "d4202ad"
  commit id: "Änderung A"
  commit id: "Änderung B" tag: "n8n-v2"
  commit id: "n8n-prod auf n8n-v2"
```

Im Beispiel liefen „Änderung A“ und „Änderung B“ erst nur in Staging. Mit dem Tag `n8n-v2` und dem letzten Commit kommen beide zusammen in die Produktion.

### Ablauf einer Freigabe

```mermaid
sequenceDiagram
  actor Dev as Wir
  participant Git as GitHub
  participant Argo as Argo CD
  participant S as n8n-staging
  participant P as n8n-prod
  Dev->>Git: Commit auf main
  Argo->>Git: holt main, spätestens nach 3 min
  Argo->>S: synchronisiert
  Dev->>S: testet
  Dev->>Git: Tag n8n-v2 auf den getesteten Commit
  Dev->>Git: targetRevision in n8n-prod.yaml auf n8n-v2
  Argo->>Git: root liest n8n-prod.yaml, n8n-prod holt n8n-v2
  Argo->>P: synchronisiert
  Dev->>P: prüft
```

Es gibt zwei Wege mit demselben Ergebnis: im Browser über GitHub und Argo CD, ganz ohne Befehle, oder mit Befehlen in PowerShell. Für den Alltag reicht der Browser.

Beide Wege brauchen dieselben vier Schritte:

1. Die Änderung auf `main` bringen und in Staging testen.
2. Den getesteten Commit mit der nächsten Version taggen, etwa `n8n-v2`.
3. `targetRevision` in `k8s/apps/n8n-prod.yaml` auf den neuen Tag setzen.
4. Die Produktion prüfen.

Vor einer neuen Version von n8n zusätzlich die Release Notes lesen und die Datenbank sichern, siehe „Konfiguration ändern“.

### Freigabe im Browser

Voraussetzung: Schreibrechte im Repo auf GitHub und die Oberfläche von Argo CD, erreichbar per Port-Forward unter <https://localhost:8080> (siehe [`k8s/argocd/`](../argocd/README.md)). Argo CD ist nur im NetLab oder über das VPN erreichbar.

**1. In Staging testen.**

- Die Änderung wie gewohnt auf `main` bringen, per Push oder direkt auf GitHub mit dem Stift „Edit this file“.
- In Argo CD die Application `n8n-staging` öffnen. Sie muss `Synced` und `Healthy` sein. Beim Sync-Status steht hinter `main` die kurze Commit-ID, die gerade läuft, etwa `75e16b0`. **Diese ID notieren.** Wer nicht warten will, klickt auf REFRESH.
- <http://n8n-staging.10-32-6-31.sslip.io> öffnen, anmelden und einen Test-Workflow laufen lassen.

**2. Den getesteten Commit taggen, als Release auf GitHub.**

- Auf der Startseite des Repos rechts unter „Releases“ auf „Draft a new release“ klicken.
- Bei „Choose a tag“ den neuen Namen eintippen, etwa `n8n-v2`, und „Create new tag: n8n-v2 on publish“ wählen. Welche Nummer frei ist, zeigt auf derselben Seite der Reiter „Tags“.
- Bei „Target“ unter „Recent commits“ genau den Commit mit der notierten ID wählen, nicht einfach `main`.
- Titel wie der Tag, also `n8n-v2`. In die Beschreibung, was neu ist. „Generate release notes“ hilft hier nicht: Es listet Pull Requests auf, wir committen direkt auf `main`. Die Commits seit der letzten Freigabe zeigt `https://github.com/freshesfaultier/cloud-services-n8n/compare/n8n-v1...main`, mit dem letzten Tag statt `n8n-v1`.
- „Publish release“ klicken. Der Tag allein ändert im Cluster noch nichts.

**3. Freigeben.**

- Auf GitHub die Datei `k8s/apps/n8n-prod.yaml` öffnen und auf den Stift „Edit this file“ klicken.
- In der Zeile `targetRevision: n8n-v1` den Tag auf `n8n-v2` ändern, sonst nichts.
- „Commit changes“ klicken, als Nachricht `k8s/apps: n8n-prod auf n8n-v2`, „Commit directly to the main branch“ lassen und bestätigen.
- `root` übernimmt die Datei nach spätestens drei Minuten, schneller mit REFRESH bei `root` in Argo CD. Danach spielt Argo CD die neue Version in die Produktion. n8n startet dabei neu (`Recreate`) und ist etwa eine Minute weg.

**4. Produktion prüfen.**

- In Argo CD die Application `n8n-prod` öffnen. Sie muss `Synced` und `Healthy` sein, beim Sync-Status steht `n8n-v2` mit der ID aus Schritt 1.
- <http://n8n.10-32-6-31.sslip.io/healthz/readiness> muss `{"status":"ok"}` zeigen, danach in der Produktion anmelden.

**Rollback im Browser:** In `k8s/apps/n8n-prod.yaml` mit dem Stift `targetRevision` wieder auf den alten Tag setzen, etwa `n8n-v1`, und committen. Argo CD spielt den alten Stand ein. Grenzen und Warnung siehe „Rollback“.

### Freigabe mit Befehlen

Derselbe Ablauf in PowerShell, alle Befehle im selben Fenster. Das Beispiel gibt n8n mehr Arbeitsspeicher und bringt das als `n8n-v2` in die Produktion.

**0. Vorbereitung**, mit verbundenem VPN:

```
cd "<Pfad zum Repo>\cloud-services-n8n"
$env:KUBECONFIG = "$PWD\infra\n8n.rke2.yaml"
git pull --tags
```

Was seit der letzten Freigabe dazugekommen ist, ohne die READMEs:

```
git log --oneline n8n-v1..origin/main -- k8s/n8n ":!*.md"
```

**1. Ändern und in Staging testen.** Datei im Editor ändern, etwa `k8s/n8n/values.yaml`, dann:

```
git add k8s/n8n/values.yaml
git commit -m "k8s/n8n: mehr Speicher für n8n"
git push
```

Etwa drei Minuten warten, dann prüfen. Erwartet: `Synced` und `Healthy`, Pods `Running`, Status `200`. Danach im Browser anmelden und einen Test-Workflow laufen lassen.

```
kubectl -n argocd get application n8n-staging
kubectl -n n8n-staging get pods
Invoke-WebRequest -UseBasicParsing http://n8n-staging.10-32-6-31.sslip.io/healthz/readiness | Select-Object StatusCode
```

**2. Den getesteten Commit taggen.** Erst die freie Nummer ansehen, dann den Commit holen, der in Staging läuft, kontrollieren und taggen:

```
git tag -l "n8n-v*"
$rev = kubectl -n argocd get application n8n-staging -o jsonpath="{.status.sync.revision}"
git log --oneline -1 $rev
git tag -a n8n-v2 $rev -m "n8n: mehr Speicher für n8n"
git push origin n8n-v2
```

**3. Freigeben.** In `k8s/apps/n8n-prod.yaml` im Editor `targetRevision: n8n-v1` auf `n8n-v2` ändern, dann:

```
git add k8s/apps/n8n-prod.yaml
git commit -m "k8s/apps: n8n-prod auf n8n-v2"
git push
```

**4. Produktion prüfen.** Die ersten beiden Befehle müssen dieselbe Commit-ID zeigen:

```
kubectl -n argocd get application n8n-prod -o jsonpath="{.status.sync.revision}"
git rev-list -n 1 n8n-v2
kubectl -n n8n-prod get pods,pvc
Invoke-WebRequest -UseBasicParsing http://n8n.10-32-6-31.sslip.io/healthz/readiness | Select-Object StatusCode
```

Erwartet: zweimal dieselbe Commit-ID, n8n mit `2/2` und `postgres-0` mit `1/1 Running`, PVC `Bound`, Status `200`.

### Welcher Stand läuft wo?

Im Browser: In Argo CD steht bei `n8n-staging` und `n8n-prod` jeweils die laufende Revision. Auf GitHub listet der Reiter „Tags“ unter „Releases“ alle Freigaben. Unter „Releases“ selbst stehen nur die, die dort im Browser angelegt wurden. `n8n-v1` fehlt deshalb, es ist nur ein Tag.

Mit Befehlen:

```
kubectl -n argocd get application n8n-staging n8n-prod -o custom-columns=NAME:.metadata.name,REVISION:.status.sync.revision,SYNC:.status.sync.status,HEALTH:.status.health.status
git tag -l "n8n-v*" -n1
```

Die erste Zeile zeigt die Commits, die gerade laufen. Die zweite listet alle Freigaben mit ihrer Nachricht.

### Rollback

`targetRevision` in `k8s/apps/n8n-prod.yaml` wieder auf den alten Tag setzen. Im Browser mit dem Stift wie oben, mit Befehlen per `git revert` des Freigabe-Commits:

```
git log --oneline -3 -- k8s/apps/n8n-prod.yaml
git revert <commit-id>
git push
```

Argo CD spielt danach den alten Stand ein.

Das hilft nicht, wenn eine neue Version von n8n die Datenbank schon migriert hat. Migrationen lassen sich nicht zurückdrehen, dann bleibt nur das Backup. **Für einen Rollback nie die Application `n8n-prod` löschen:** Der Finalizer löscht sonst die Datenbank der Produktion mit, siehe „Daten und Abbau“.

### Regeln

- Einen Tag nie verschieben, löschen oder neu vergeben. Er steht für genau einen geprüften Stand.
- Nur Commits taggen, die in Staging `Synced` und `Healthy` waren und auf GitHub einen grünen Haken haben.
- `values-prod.yaml` muss im getaggten Commit liegen. Eine Änderung daran kommt erst mit dem nächsten Tag in die Produktion.
- `n8n-prod.yaml` selbst liest `root` von `main`. Jede Änderung an dieser Datei wirkt sofort, nicht nur die an `targetRevision`. Sie gehört deshalb wie eine Freigabe behandelt.
- Den Encryption Key der Produktion nie ändern, solange die Datenbank Daten hat, siehe „Secrets“.

### Warum ein Tag

| Weg | Freigabe | Haken |
| --- | --- | --- |
| Sync von Hand, Produktion folgt `main` ohne `automated` | in Argo CD auf Sync klicken | nimmt den neuesten Stand von `main`, auch Commits, die nie in Staging liefen. Ohne `automated` kein `selfHeal` |
| eigener Branch `prod`, Freigabe per Pull Request | `main` in `prod` mergen | Umgebungs-Branches laufen leicht auseinander, Korrekturen müssen in beide |
| GitHub Action setzt Tag und öffnet Pull Request | Knopf in GitHub Actions | mehr Aufwand, später als Ausbau möglich |
| **Git-Tag, gewählt** | Tag setzen, `targetRevision` ändern | zwei kleine Schritte je Freigabe |

Mit dem Tag bekommt die Produktion genau den Commit, der in Staging lief. Jede Freigabe ist ein Commit im Verlauf, ein Rollback ein `git revert`. Und weil sich der Tag nur bewusst ändert, darf auch die Produktion automatisch synchronisieren und behält `selfHeal`.

## Secrets

Fünf Werte stehen versiegelt in `values-staging.yaml`. Jeder gilt nur für seinen Namen und den Namespace `n8n-staging`. Dieselben fünf stehen für `n8n-prod` in `values-prod.yaml`, die Klartexte dort unter „n8n Encryption Key Prod“ und „n8n Owner Prod“. Für eine weitere Umgebung oder ein Deployment in einem anderen OpenStack-Projekt, dessen Controller einen anderen Schlüssel hat, müssen alle fünf neu versiegelt werden. Im zweiten Fall vorher das Zertifikat dieses Controllers holen, siehe [`k8s/sealed-secrets/`](../sealed-secrets/README.md).

| Wert in `values-staging.yaml` | Secret, Schlüssel | Klartext | Ändern |
| --- | --- | --- | --- |
| `postgres.sealedPassword` | `postgres`, `password` | nirgends, zufällig erzeugt | erst in der Datenbank (`ALTER USER n8n PASSWORD '…';`), dann neu versiegeln. PostgreSQL liest das Secret nur beim allerersten Start |
| `n8n.sealedRunnersAuthToken` | `n8n`, `runners-auth-token` | nirgends, zufällig erzeugt | jederzeit, beide Container lesen dasselbe Secret |
| `n8n.sealedEncryptionKey` | `n8n`, `encryption-key` | Passwort-Manager, „n8n Encryption Key Staging“ | **nie**, solange die Datenbank Daten hat. Mit einem anderen Key startet n8n nicht, und die gespeicherten Zugangsdaten sind unlesbar |
| `n8n.owner.sealedEmail` | `n8n`, `owner-email` | Passwort-Manager, „n8n Owner Staging“ | jederzeit, n8n übernimmt sie beim nächsten Start |
| `n8n.owner.sealedPasswordHash` | `n8n`, `owner-password-hash` | Passwort im Passwort-Manager, hier nur der bcrypt-Hash | jederzeit, neuer Hash, n8n übernimmt ihn beim nächsten Start |

Die Rezepte unten sind für Windows PowerShell 5.1 im Repo-Ordner. Sie zeigen nur den versiegelten Wert, nie den Klartext. Werte aus dem Passwort-Manager nur aus Buchstaben und Ziffern erzeugen, Sonderzeichen machen in PowerShell 5.1 Ärger. Statt `n8n-staging` den Namespace der Umgebung einsetzen.

**Zufälliger Wert** (Passwort der Datenbank, Runner-Token). Für das Runner-Token Name `n8n` und Schlüssel `runners-auth-token` einsetzen:

```
$bytes = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$wert = -join ($bytes | ForEach-Object { $_.ToString('x2') })
$json = kubectl create secret generic postgres -n n8n-staging --from-literal="password=$wert" --dry-run=client -o json | kubeseal --cert k8s/sealed-secrets/sealed-secrets-cert.pem -o json
Remove-Variable wert, bytes
($json | Out-String | ConvertFrom-Json).spec.encryptedData.password
```

1. Würfelt 64 Hex-Zeichen mit dem Zufallsgenerator für Kryptografie.
2. Baut daraus ein Secret, ohne es anzulegen (`--dry-run=client`), und verschlüsselt es für genau diesen Namen und Namespace.
3. Gibt nur den verschlüsselten Wert aus. Er kommt an die passende Stelle in `values-staging.yaml`.

**Encryption Key:** erst im Passwort-Manager erzeugen (64 Zeichen), dann:

```
$sec = Read-Host -AsSecureString "Encryption Key"
$key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$json = kubectl create secret generic n8n -n n8n-staging --from-literal="encryption-key=$key" --dry-run=client -o json | kubeseal --cert k8s/sealed-secrets/sealed-secrets-cert.pem -o json
Remove-Variable key, sec
($json | Out-String | ConvertFrom-Json).spec.encryptedData.'encryption-key'
```

**Owner:** Passwort im Passwort-Manager erzeugen (32 Zeichen), die Adresse frei wählen und dort ablegen. Ohne Mailserver braucht n8n keine echte Adresse. Gut geeignet ist eine Adresse unter `example.com`: Die Domain ist für Beispiele reserviert, Mails dorthin landen bei niemandem. Die tatsächliche Adresse steht nur versiegelt im Repo, damit der Anmeldename nicht öffentlich ist. Für den Hash einmalig `python -m pip install --user bcrypt`, dann:

```
$mail = Read-Host "Adresse"
$sec = Read-Host -AsSecureString "Passwort"
$pw = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
$hash = [string]($pw | python -c "import sys,bcrypt; pw=sys.stdin.readline().rstrip('\r\n').encode(); print(bcrypt.hashpw(pw, bcrypt.gensalt(rounds=10, prefix=b'2a')).decode())")
Remove-Variable pw, sec
if ($LASTEXITCODE -ne 0 -or -not ($hash -match '^\$2a\$10\$.{53}$')) { throw "Kein gültiger Hash, nichts versiegelt" }
$json = kubectl create secret generic n8n -n n8n-staging --from-literal="owner-email=$mail" --from-literal="owner-password-hash=$hash" --dry-run=client -o json | kubeseal --cert k8s/sealed-secrets/sealed-secrets-cert.pem -o json
Remove-Variable hash
$enc = ($json | Out-String | ConvertFrom-Json).spec.encryptedData
"owner.sealedEmail: " + $enc.'owner-email'
"owner.sealedPasswordHash: " + $enc.'owner-password-hash'
```

Der Hash ist bcrypt im selben Format, das n8n selbst nutzt (`$2a$`, Kostenfaktor 10). Das Passwort geht über die Standardeingabe an Python, nicht als Argument. Die Prüfung in der fünften Zeile verhindert, dass ein leerer Hash versiegelt wird, falls Python `bcrypt` nicht findet.

## Daten und Abbau

Die Platte von PostgreSQL liegt in `csi-cinder-delete`, und das StatefulSet löscht seine PVC mit, wenn es selbst gelöscht wird (`persistentVolumeClaimRetentionPolicy`). Zusammen mit dem Finalizer der Application heißt das: **Löschen der Application löscht die Datenbank samt Volume**, also alle Workflows und Zugangsdaten. Das ist für den Abbau vor `terraform destroy` gewollt, sonst bliebe das Volume in OpenStack liegen und belegte Quota. Es gilt aber auch, wenn jemand `k8s/apps/n8n-staging.yaml` löscht, denn `root` synchronisiert mit `prune`. Bei `k8s/apps/n8n-prod.yaml` verhindert das die Annotation `argocd.argoproj.io/sync-options: Prune=false`: Fehlt die Datei, läuft die Produktion weiter, und `root` zeigt `OutOfSync`. Gegen Löschen von Hand, mit `kubectl` oder in Argo CD, schützt sie nicht.

Schutz vor Datenverlust ist nicht `csi-cinder-retain`, sondern ein Backup: Velero, spätestens in W13. Ein Retain-Volume würde ein neuer Cluster ohnehin nicht wieder einhängen. Der Owner kommt nach einem Neuaufbau aus Git zurück, die Workflows nicht.

**Abbau**, entspricht einem `helm uninstall`. Erst `root` löschen, sonst legt es die Application gleich wieder an:

```
kubectl -n argocd delete application root
kubectl -n argocd delete application n8n-staging n8n-prod
kubectl get pvc -n n8n-staging
kubectl get pvc -n n8n-prod
kubectl get pv
openstack volume list
```

Die PVC `data-postgres-0` und ihr Volume `pvc-…` dürfen nicht mehr auftauchen. Den Namespace löscht Argo CD nicht, er kostet nichts und verschwindet mit dem Cluster.

**Ohne Argo CD**, etwa zum Ausprobieren in einem anderen Cluster mit Sealed Secrets und passend versiegelten Werten:

```
helm install n8n k8s/n8n -n n8n-staging --create-namespace -f k8s/n8n/values-staging.yaml
helm uninstall n8n -n n8n-staging
```

Auch hier verschwindet die PVC mit dem StatefulSet. Der Namespace hat dann allerdings nicht das Label für `restricted`, das setzt nur die Application.

## Troubleshooting

| Problem | Ursache und Lösung |
| --- | --- |
| Pods hängen in `CreateContainerConfigError` | Ein Secret fehlt. `kubectl -n n8n-staging describe sealedsecret`: „no key could decrypt secret“ heißt, der Schlüssel von Sealed Secrets wurde nach dem Neuaufbau nicht zurückgespielt |
| PostgreSQL hängt nach `server started`, oder das Log zeigt in Schleife `the database system is starting up` | AppArmor verbietet Signale zwischen Prozessen im Container (Ubuntu 26.04 mit containerd bis 2.3.7). Test: `kubectl -n n8n-staging exec postgres-0 -- sh -c 'kill -URG 1'` meldet `Permission denied`. Läuft [`apparmor-signals`](../apparmor-signals/README.md)? Pods, die vor ihm gestartet sind, neu starten. Brach die erste Einrichtung ab, fehlt die Datenbank `n8n`: Staging ohne Daten, dann PVC und Pod löschen (`kubectl -n n8n-staging delete pvc data-postgres-0 --wait=false`, dann `kubectl -n n8n-staging delete pod postgres-0`) |
| Kein Pod erscheint, obwohl Deployment oder StatefulSet steht | Meist hat Pod Security Admission den Pod abgewiesen (`violates PodSecurity "restricted"`). Die Events nennen die fehlende Angabe: `kubectl -n n8n-staging describe statefulset postgres` bzw. `describe replicaset` |
| PVC bleibt `Pending` | Cinder legt das Volume erst an, wenn der Pod einem Knoten zugeteilt ist. `kubectl -n n8n-staging describe pvc data-postgres-0`, steht dort etwas von Quota, sind die 20 Volumes des Projekts belegt |
| n8n startet beim ersten Aufbau ein, zwei Mal neu | normal, solange PostgreSQL noch nicht bereit ist. Mehr Neustarts: `kubectl -n n8n-staging logs deploy/n8n -c n8n --previous` |
| n8n meldet `password authentication failed` | Das Passwort im Secret passt nicht mehr zur Datenbank, siehe Tabelle unter „Secrets“ |
| Keine Zeile `Registered runner` im Log, Code-Nodes scheitern | Log des Sidecars ansehen: `kubectl -n n8n-staging logs deploy/n8n -c task-runner`. Beide Container lesen das Token aus demselben Secret, nach einer Änderung startet die Prüfsumme den Pod neu |
| Anmeldung als Owner scheitert | Steht `Owner was set up successfully` im Log? Wenn ja, passt der Hash nicht zum Passwort im Passwort-Manager: neu versiegeln wie unter „Secrets“ |
| Anmeldung scheint zu klappen, aber man landet wieder auf der Anmeldeseite | `N8N_SECURE_COOKIE` muss ohne HTTPS `false` sein |
| `n8n-staging.10-32-6-31.sslip.io` liefert 404 | Traefik kennt keine passende Route. `kubectl -n n8n-staging describe httproute n8n` muss `Accepted` und `ResolvedRefs` zeigen, siehe auch [`k8s/traefik/`](../traefik/README.md#troubleshooting) |
| Log von PostgreSQL zeigt `could not resize shared memory segment` | `/dev/shm` ist in Kubernetes nur 64 MiB groß. Bei unseren Datenmengen nicht zu erwarten, sonst ein `emptyDir` mit `medium: Memory` unter `/dev/shm` einhängen |
