#!/usr/bin/env bash
# Startet unser n8n-Image mit PostgreSQL und Task Runner aus
# app/docker-compose.yml und prüft, ob das Zusammenspiel klappt:
#   1. n8n wird bereit, also Datenbank erreichbar und Tabellen angelegt
#   2. im Image steckt die Version aus app/base-image.txt
#   3. beide Task Runner (JavaScript und Python) melden sich bei n8n an
#
# Nicht geprüft: ob ein Workflow durchläuft. Das zeigt Staging.
#
# Aufruf, auch lokal in Git Bash, vorher das Image bauen:
#   docker build -t cloud-services-n8n/n8n:local app
#   bash .github/scripts/image-testen.sh

set -euo pipefail
cd "$(dirname "$0")/../../app"

# Eigener Projektname, also eigene Container und Volumes. Das Aufräumen am
# Ende löscht die Volumes und darf nie ein lokales n8n (Projekt n8n-local)
# treffen.
dc() {
  docker compose -p n8n-test "$@"
}

# Die Werte gelten nur für diesen Test und verschwinden mit ihm. Umgebungs-
# variablen gehen vor, eine vorhandene app/.env stört also nicht.
POSTGRES_PASSWORD=$(openssl rand -hex 24)
N8N_ENCRYPTION_KEY=$(openssl rand -hex 24)
N8N_RUNNERS_AUTH_TOKEN=$(openssl rand -hex 24)
export POSTGRES_PASSWORD N8N_ENCRYPTION_KEY N8N_RUNNERS_AUTH_TOKEN

# Läuft immer am Ende, auch nach einem Fehler. Dann vorher die Logs zeigen,
# denn mit den Containern sind auch sie weg.
aufraeumen() {
  code=$?
  if [ "$code" -ne 0 ]; then
    echo "FEHLER  Test gescheitert, Zustand und letzte Logzeilen:"
    dc ps -a || true
    dc logs --tail 40 || true
  fi
  dc down -v >/dev/null 2>&1 || true
  exit "$code"
}
trap aufraeumen EXIT

# --wait wartet auf die Healthchecks aus der Compose-Datei. Der von n8n
# fragt /healthz/readiness ab, das antwortet erst, wenn die Datenbank
# verbunden und alle Migrationen gelaufen sind.
# --no-build: genau das vorher gebaute Image testen, nicht neu bauen.
dc up -d --wait --wait-timeout 300 --no-build
echo "ok      n8n ist bereit"

# Aus docker.io/n8nio/n8n:3.5.5@sha256:... wird 3.5.5
soll=$(sed -n 's/^[^#].*:\(.*\)@sha256:.*/\1/p' base-image.txt)
ist=$(curl -fsS http://localhost:5678/metrics | sed -n 's/^n8n_version_info{version="v\([^"]*\)".*/\1/p')
if [ -z "$soll" ] || [ "$ist" != "$soll" ]; then
  echo "FEHLER  Version im Image: ${ist:-unbekannt}, in base-image.txt: ${soll:-unbekannt}"
  exit 1
fi
echo "ok      Version $ist"

# n8n meldet im Log: Registered runner "launcher-javascript" (...)
# Die Runner versuchen es anfangs in wachsenden Abständen bis 30 Sekunden,
# deshalb bis zu zwei Minuten warten.
for runner in javascript python; do
  angemeldet=nein
  for _ in $(seq 1 24); do
    logs=$(dc logs --no-log-prefix n8n)
    if grep -q "Registered runner \"launcher-$runner\"" <<<"$logs"; then
      angemeldet=ja
      break
    fi
    sleep 5
  done
  if [ "$angemeldet" = nein ]; then
    echo "FEHLER  Task Runner für $runner hat sich nicht angemeldet"
    exit 1
  fi
  echo "ok      Task Runner für $runner angemeldet"
done
