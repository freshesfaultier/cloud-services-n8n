#!/usr/bin/env bash
# Vergleicht die Image-Versionen aus app/ (lokaler Start) mit denen aus
# k8s/n8n/ (Cluster). Beide nennen dieselben Images an eigener Stelle. Wird
# bei einem Update eine Stelle vergessen, läuft lokal etwas anderes als im
# Cluster, oder n8n und Task Runner passen nicht zusammen.
#
# Maßgeblich ist k8s/n8n/values.yaml, damit läuft der Cluster.
#
# Aufruf, auch lokal in Git Bash:  bash .github/scripts/versionen-pruefen.sh
# Braucht yq (https://github.com/mikefarah/yq), auf GitHub ist es dabei.

set -euo pipefail
cd "$(dirname "$0")/../.."

values=k8s/n8n/values.yaml
compose=app/docker-compose.yml
fehler=0

# Image aus values.yaml, zusammengesetzt wie in den Vorlagen des Charts:
# registry/repository:tag@digest
image() {
  yq "$1 | .registry + \"/\" + .repository + \":\" + .tag + \"@\" + .digest" "$values"
}

# vergleiche <Fundstelle> <Wert dort> <Wert aus values.yaml>
vergleiche() {
  if [ "$2" = "$3" ]; then
    echo "ok      $1"
  else
    echo "FEHLER  $1"
    echo "          dort:        ${2:-(nichts gefunden)}"
    echo "          values.yaml: $3"
    fehler=1
  fi
}

n8n=$(image .n8n.image)
runner=$(image .n8n.runners.image)
postgres=$(image .postgres.image)
n8n_tag=$(yq .n8n.image.tag "$values")
runner_tag=$(yq .n8n.runners.image.tag "$values")

# n8n: das Basis-Image steht in app/ zweimal
vergleiche "n8n in app/base-image.txt" "$(sed -e '/^#/d' -e '/^[[:space:]]*$/d' app/base-image.txt)" "$n8n"
vergleiche "n8n in app/Dockerfile (N8N_BASE)" "$(sed -n 's/^ARG N8N_BASE=//p' app/Dockerfile)" "$n8n"

# Task Runner und PostgreSQL stehen in app/ nur in der Compose-Datei
vergleiche "Task Runner in $compose" "$(yq '.services.task-runner.image' "$compose")" "$runner"
vergleiche "PostgreSQL in $compose" "$(yq .services.postgres.image "$compose")" "$postgres"

# Innerhalb des Charts: Der Runner muss genau zur Version von n8n passen,
# 3.5.5-distroless gehört zu 3.5.5. appVersion dient der Anzeige.
vergleiche "Version des Task Runners in $values" "${runner_tag%%-*}" "$n8n_tag"
vergleiche "appVersion in k8s/n8n/Chart.yaml" "$(yq .appVersion k8s/n8n/Chart.yaml)" "$n8n_tag"

if [ "$fehler" -ne 0 ]; then
  echo
  echo "Die Versionen passen nicht zusammen. Bei einem Update alle Stellen ändern."
  exit 1
fi
