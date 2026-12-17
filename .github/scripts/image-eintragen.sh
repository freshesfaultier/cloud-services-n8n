#!/usr/bin/env bash
# Trägt die getesteten Images ins Chart k8s/n8n/ ein:
#   n8n          unser Image aus der Registry, kommt als Argument
#   Task Runner  aus app/docker-compose.yml
#   PostgreSQL   aus app/docker-compose.yml
# Alle drei zusammen, weil sie zusammen getestet wurden und der Task Runner
# genau zur Version von n8n passen muss.
#
# Ruft die Pipeline nach dem Hochladen auf, siehe workflows/image.yml.
# Ändert nur Dateien, committet nichts. Aufruf:
#   bash .github/scripts/image-eintragen.sh <registry>/<name>:<tag>@sha256:<digest>

set -euo pipefail
cd "$(dirname "$0")/../.."

values=k8s/n8n/values.yaml
chart=k8s/n8n/Chart.yaml
compose=app/docker-compose.yml

# setze <Datei> <Schlüssel> <Wert>: ändert genau eine Zeile. yq nennt die
# Zeile, sed ersetzt dort den Wert. yq könnte auch selbst schreiben, würde
# dabei aber die Formatierung der ganzen Datei ändern.
setze() {
  local alt zeile
  alt=$(yq "$2" "$1")
  if [ "$alt" = "$3" ]; then return; fi
  zeile=$(yq "$2 | line" "$1")
  sed -i -E "${zeile}s|^( *[A-Za-z]+: ).*|\1\"$3\"|" "$1"
  if [ "$(yq "$2" "$1")" != "$3" ]; then
    echo "FEHLER  $2 in $1 ließ sich nicht ändern"
    exit 1
  fi
  echo "neu     $2: $alt -> $3"
}

# trage_ein <Schlüssel> <Image>: zerlegt registry/name:tag@digest in die vier
# Werte, aus denen die Vorlagen das Image wieder zusammensetzen
trage_ein() {
  if ! [[ "$2" =~ ^([^/]+)/([^:@]+):([^:@]+)@(sha256:[0-9a-f]{64})$ ]]; then
    echo "FEHLER  kein Image mit Registry, Tag und Digest: ${2:-(leer)}"
    exit 1
  fi
  local teile=("${BASH_REMATCH[@]}")
  setze "$values" "$1.registry" "${teile[1]}"
  setze "$values" "$1.repository" "${teile[2]}"
  setze "$values" "$1.tag" "${teile[3]}"
  setze "$values" "$1.digest" "${teile[4]}"
}

trage_ein .n8n.image "${1:-}"
trage_ein .n8n.runners.image "$(yq '.services.task-runner.image' "$compose")"
trage_ein .postgres.image "$(yq .services.postgres.image "$compose")"

# Aus docker.io/n8nio/n8n:3.5.5@sha256:... wird 3.5.5
setze "$chart" .appVersion "$(sed -n 's/^[^#].*:\(.*\)@sha256:.*/\1/p' app/base-image.txt)"
