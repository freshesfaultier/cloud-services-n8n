#!/usr/bin/env bash
# Prüft, ob die Versionen von n8n und Task Runner zusammenpassen, in app/
# (lokaler Start und Image) und in k8s/n8n/ (Cluster).
#
# Versionen ändert man nur in app/. Die Pipeline testet sie und trägt sie
# danach selbst in k8s/n8n/ ein (image-eintragen.sh). Zwischen beiden Commits
# ist das Chart kurz hinterher, das ist nur ein Hinweis und kein Fehler.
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

# Version von n8n aus einem Image: aus docker.io/n8nio/n8n:3.5.5@sha256:...
# wird 3.5.5, ebenso aus 3.5.5-distroless und 3.5.5-0fd31ec
version() {
  sed -E 's/@.*//; s/.*://; s/-.*//' <<<"$1"
}

# vergleiche <Was> <Ist> <Soll>
vergleiche() {
  if [ "$2" = "$3" ]; then
    echo "ok      $1"
  else
    echo "FEHLER  $1"
    echo "          ist:  ${2:-(nichts gefunden)}"
    echo "          soll: $3"
    fehler=1
  fi
}

# hinweis <Was> <in app/> <im Chart>
hinweis() {
  if [ "$2" != "$3" ]; then
    echo "Hinweis $1 im Chart weicht von app/ ab: $3 statt $2"
    echo "          Die Pipeline trägt es nach bestandenem Test ein."
  fi
}

basis=$(sed -e '/^#/d' -e '/^[[:space:]]*$/d' app/base-image.txt)
runner=$(yq '.services.task-runner.image' "$compose")
postgres=$(yq .services.postgres.image "$compose")
chart_n8n=$(image .n8n.image)
chart_runner=$(image .n8n.runners.image)

# app/: Das Basis-Image steht zweimal, der Runner muss genau zu n8n passen
vergleiche "app/Dockerfile (N8N_BASE) wie app/base-image.txt" "$(sed -n 's/^ARG N8N_BASE=//p' app/Dockerfile)" "$basis"
vergleiche "app/: Task Runner passt zu n8n" "$(version "$runner")" "$(version "$basis")"

# k8s/n8n/: dieselbe Regel für das, was im Cluster läuft
vergleiche "Chart: Task Runner passt zu n8n" "$(version "$chart_runner")" "$(version "$chart_n8n")"
vergleiche "Chart: appVersion passt zu n8n" "$(yq .appVersion k8s/n8n/Chart.yaml)" "$(version "$chart_n8n")"

hinweis "n8n" "$(version "$basis")" "$(version "$chart_n8n")"
hinweis "Task Runner" "$runner" "$chart_runner"
hinweis "PostgreSQL" "$postgres" "$(image .postgres.image)"

if [ "$fehler" -ne 0 ]; then
  echo
  echo "Die Versionen passen nicht zusammen. In app/ alle Stellen ändern, siehe app/README.md."
  exit 1
fi
