# app

n8n als Container: das Image, das wir bauen, und ein lokaler Start mit Docker Compose.

| Datei | Inhalt |
| --- | --- |
| [`Dockerfile`](Dockerfile) | unser n8n-Image, Basis per Digest gepinnt |
| [`base-image.txt`](base-image.txt) | genau diese Basis, als eine Zeile für die Pipeline |
| [`docker-compose.yml`](docker-compose.yml) | n8n, PostgreSQL und Task Runner für den lokalen Start |
| [`env.example`](env.example) | Vorlage für `.env`, drei Werte |

## Lokal starten

Docker Desktop oder Docker Engine wird vorausgesetzt. Im Ordner `app/`:

```
Copy-Item env.example .env
```

Die drei Werte in `.env` setzen, der Befehl dafür steht in der Datei. Dann:

```
docker compose up -d --build
```

Der erste Start dauert ein bis zwei Minuten, n8n legt dabei alle Tabellen in PostgreSQL an. Wann es so weit ist:

```
docker compose ps
```

Steht n8n auf `healthy`, ist <http://localhost:5678> erreichbar. Beim ersten Aufruf legst du das Admin-Konto im Browser an. Es liegt in der Datenbank und bleibt erhalten.

Weitere Befehle:

```
docker compose logs -f n8n
```

```
docker compose down
```

`down` stoppt alles, die Daten bleiben in den Volumes. `docker compose down -v` löscht auch die Volumes, dann ist die Datenbank leer und das Admin-Konto weg.

## Was hier wie im Cluster ist, und was nicht

Compose und das Helm-Chart beschreiben dieselben drei Bausteine. Die Versionen sind absichtlich identisch, sonst testet man lokal etwas anderes, als später läuft. **Bei einem Update müssen beide Seiten geändert werden**, also `app/base-image.txt`, `app/Dockerfile`, `app/docker-compose.yml` und `n8n.image` sowie `n8n.runners.image` in [`k8s/n8n/values.yaml`](../k8s/n8n/values.yaml). Wird eine Stelle vergessen, meldet das die [Prüfung nach dem Push](../README.md#prüfung-bei-jedem-push).

| Thema | Lokal | Im Cluster |
| --- | --- | --- |
| n8n und Task Runner | zwei Container, geteiltes Netz über `network_mode` | zwei Container in einem Pod |
| Geheimnisse | `.env` auf dem eigenen Rechner | SealedSecret im Repo, entschlüsselt im Cluster |
| Datenbank-Prüfung | `pg_isready` | TCP-Port, weil Exec-Probes auf Ubuntu 26.04 an AppArmor scheitern (siehe [`k8s/apparmor-signals/`](../k8s/apparmor-signals/README.md)) |
| Admin-Konto | einmal im Browser anlegen | aus Umgebungsvariablen, bei jedem Start neu gesetzt |
| Adresse | `http://localhost:5678` | Traefik, `n8n-staging.10-32-6-31.sslip.io` |

Der Task Runner braucht das geteilte Netz, weil der Broker in n8n nur auf `127.0.0.1:5679` lauscht. Im Cluster ergibt sich das aus dem Pod, lokal steht dafür `network_mode: "service:n8n"` in der Compose-Datei.

## Warum das Image nur eine Stufe hat

Ein mehrstufiger Build trennt Bauen von Ausliefern: In der ersten Stufe stehen Compiler und Entwicklungspakete, in die zweite kommt nur das fertige Ergebnis. Das lohnt sich, wenn es etwas zu übersetzen gibt.

Bei n8n gibt es das nicht. Das offizielle Image ist fertig, wir setzen nur die Version fest und ergänzen Labels. Eine zweite Stufe würde das Image weder kleiner noch sicherer machen.

Sobald wir eigene Nodes schreiben, ändert sich das: Dann wird TypeScript übersetzt, und nur das Ergebnis gehört ins Image. Das Gerüst dafür steht auskommentiert im [`Dockerfile`](Dockerfile).

## Warum überhaupt ein eigenes Image

Drei Gründe:

1. Nur so lässt sich die Version per **Digest** festnageln. Ein Tag kann neu gesetzt werden, ein Digest nicht. Damit baut die Pipeline morgen dasselbe Image wie heute, und ein Rollback landet wirklich beim alten Stand.
2. Es ist der Ort, an dem eigene Nodes dazukommen.
3. Die Pipeline braucht etwas, das sie in eine Registry pushen kann.

Die Pipeline baut und testet das Image bei jeder Änderung in diesem Ordner und lädt es nach `ghcr.io` hoch, siehe [Image bauen, testen und hochladen](../README.md#image-bauen-testen-und-hochladen).

**Noch offen:** Das Chart in `k8s/n8n/` zieht bisher das offizielle Image direkt, nicht unseres. Als Nächstes wird `n8n.image` im Chart umgestellt. Bis dahin sind die Digests in beiden Dateien gleich, es läuft also dieselbe Version.

## Troubleshooting

| Problem | Ursache und Lösung |
| --- | --- |
| `POSTGRES_PASSWORD: In .env setzen` beim Start | `.env` fehlt oder ein Wert ist leer. `env.example` kopieren und ausfüllen |
| n8n bleibt auf `starting` | Beim ersten Start laufen die Migrationen, das dauert. `docker compose logs -f n8n` zeigt den Fortschritt |
| n8n startet neu, im Log steht `password authentication failed` | Das Passwort in `.env` wurde nach dem ersten Start geändert. PostgreSQL übernimmt `POSTGRES_PASSWORD` nur beim Anlegen. `docker compose down -v` und neu starten, dabei gehen die lokalen Daten verloren |
| Gespeicherte Zugangsdaten sind plötzlich unlesbar | `N8N_ENCRYPTION_KEY` wurde geändert. Alten Wert zurücksetzen |
| Port 5678 belegt | In `docker-compose.yml` unter `ports` auf `5679:5678` ändern |
| Code-Node schlägt fehl | Der Task Runner läuft nicht oder hat ein anderes Token. `docker compose logs task-runner`, und prüfen, dass `N8N_RUNNERS_AUTH_TOKEN` in beiden Containern aus derselben Zeile kommt |
