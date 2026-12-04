# Sealed Secrets

Secrets gehören nicht ins Repo, schon gar nicht in ein öffentliches. Ein Kubernetes-Secret ist nur Base64-kodiert, das kann jeder zurückwandeln. Sealed Secrets löst das so:

1. Im Cluster läuft der Sealed-Secrets-Controller. Er hat ein Schlüsselpaar, den privaten Schlüssel kennt nur er.
2. Lokal baut man ein Secret wie gewohnt, wendet es aber nicht an, sondern gibt es an `kubeseal`. Das verschlüsselt es mit dem öffentlichen Schlüssel zu einem `SealedSecret`.
3. Das `SealedSecret` darf ins Repo. Ohne den privaten Schlüssel ist es wertlos.
4. Argo CD wendet es an, der Controller entschlüsselt es und legt daraus ein normales Secret an.

Der Controller kommt über Argo CD aus [`k8s/apps/sealed-secrets.yaml`](../apps/sealed-secrets.yaml) in den Namespace `kube-system`.

| Datei | Inhalt |
| ----- | ------ |
| [`sealed-secrets-cert.pem`](sealed-secrets-cert.pem) | öffentlicher Schlüssel des Controllers, damit kann jeder verschlüsseln, auch ohne Zugang zum Cluster |

## kubeseal installieren

Einmal pro Rechner. Windows, PowerShell:

```
$v = "0.41.2"
$dir = "$env:LOCALAPPDATA\Programs\kubeseal"
New-Item -ItemType Directory -Force $dir | Out-Null
Invoke-WebRequest "https://github.com/bitnami/sealed-secrets/releases/download/v$v/kubeseal-$v-windows-amd64.tar.gz" -OutFile "$env:TEMP\kubeseal.tar.gz"
tar -xzf "$env:TEMP\kubeseal.tar.gz" -C $dir kubeseal.exe
[Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path", "User") + ";$dir", "User")
```

Danach ein neues Terminal öffnen, dann zeigt `kubeseal --version` die Version. macOS: `brew install kubeseal`. Linux: dieselbe Datei mit `linux-amd64` aus den [Releases](https://github.com/bitnami/sealed-secrets/releases).

## Ein Secret verschlüsseln

Ein Beispiel für die Secrets von n8n. `--dry-run=client -o yaml` legt nichts im Cluster an, sondern gibt das Secret nur aus:

```
kubectl create secret generic n8n-secrets -n n8n-staging --from-literal=N8N_ENCRYPTION_KEY=<wert> --dry-run=client -o yaml | kubeseal --cert k8s/sealed-secrets/sealed-secrets-cert.pem -o yaml | Out-File -Encoding ascii k8s/n8n/sealed-secret-staging.yaml
```

In PowerShell 5.1 immer `Out-File -Encoding ascii` statt `>`. Dort schreibt `>` UTF-16, und damit kommen `kubectl` und Argo CD nicht klar. In bash und PowerShell 7 geht `>`.

- Ein `SealedSecret` gilt nur für genau diesen Namen und Namespace. Für Staging und Produktion braucht es also je eines.
- Den Klartext nicht in einer Datei im Repo zwischenspeichern. Wer die Werte kennen muss, findet sie im Passwort-Manager der Gruppe.
- Ändern heißt: neu verschlüsseln und die Datei ersetzen.

## Schlüssel sichern

**Wichtig.** Nach einem `terraform destroy` ist der private Schlüssel weg. Ein neuer Controller erzeugt einen neuen und kann die `SealedSecret`s im Repo nicht mehr entschlüsseln. Deshalb liegt der Schlüssel im Passwort-Manager der Gruppe.

Der Controller erneuert den Schlüssel nicht automatisch (`keyrenewperiod: "0"`). Es gibt also genau einen, und er muss nur einmal gesichert werden. Die Kehrseite: Gerät er in falsche Hände, muss man einen neuen erzeugen und alle Secrets neu verschlüsseln.

Gesichert wird nach der ersten Installation, und nur dann. Nie in den Repo-Ordner schreiben:

```
kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml | Out-File -Encoding ascii "$env:TEMP\sealed-secrets-key.yaml"
```

Die Datei, etwa 7 KB, als Anhang im Passwort-Manager der Gruppe ablegen, notfalls ihren Inhalt als sichere Notiz. Dann die Datei löschen:

```
Remove-Item "$env:TEMP\sealed-secrets-key.yaml"
```

## Nach einem Neuaufbau: Schlüssel zurückspielen

Der einzige Handgriff für Sealed Secrets. Sobald die Knoten `Ready` sind, die Sicherung aus dem Passwort-Manager als `$env:TEMP\sealed-secrets-key.yaml` speichern, dann:

```
kubectl -n kube-system delete secret -l sealedsecrets.bitnami.com/sealed-secrets-key
kubectl apply -f "$env:TEMP\sealed-secrets-key.yaml"
kubectl -n kube-system rollout restart deployment sealed-secrets-controller
Remove-Item "$env:TEMP\sealed-secrets-key.yaml"
```

1. Löscht den Schlüssel, den der neue Controller womöglich schon selbst erzeugt hat. Läuft er noch nicht, meldet der Befehl `No resources found`.
2. Spielt den gesicherten Schlüssel ein.
3. Startet den Controller neu, er liest seine Schlüssel nur beim Start. Gibt es ihn noch nicht, meldet der Befehl `not found`, dann findet er den Schlüssel beim ersten Start von selbst.

Prüfen: Der öffentliche Schlüssel muss mit dem im Repo übereinstimmen.

```
kubeseal --fetch-cert | Out-File -Encoding ascii "$env:TEMP\cert.pem"
Compare-Object (Get-Content "$env:TEMP\cert.pem") (Get-Content k8s/sealed-secrets/sealed-secrets-cert.pem)
```

Keine Ausgabe heißt gleich. Secrets, die schon im Cluster sein sollten, legt der Controller nach dem Neustart an.

**Erstmals eingerichtet am 04.12.2026:** Controller über Argo CD etwa 20 s nach dem Push, Schlüssel gesichert, Test-Secret entschlüsselt.

## Troubleshooting

| Problem | Lösung |
| ------- | ------ |
| `SealedSecret` steht da, das Secret fehlt | `kubectl -n <namespace> describe sealedsecret <name>`. „no key could decrypt secret“ heißt: falscher Schlüssel, siehe „Schlüssel zurückspielen“ |
| `kubeseal: cannot fetch certificate` | Ohne `--cert` fragt kubeseal den Controller im Cluster. Mit `--cert k8s/sealed-secrets/sealed-secrets-cert.pem` geht es ohne Cluster |
| Chart-Adresse `bitnami-labs.github.io/sealed-secrets` liefert 404 | Das Projekt ist zu `bitnami` umgezogen, richtig ist `https://bitnami.github.io/sealed-secrets` |
