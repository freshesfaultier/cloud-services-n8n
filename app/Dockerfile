# syntax=docker/dockerfile:1
#
# Unser n8n-Image. Es baut auf dem offiziellen auf und ist bewusst dünn.
# Seine Aufgaben:
#   1. die Version festnageln, per Digest statt per Tag
#   2. Herkunft dokumentieren, damit die Registry das Image dem Repo zuordnet
#   3. der Ort sein, an dem eigene Nodes dazukommen
#
# Der Standardwert von N8N_BASE muss mit app/base-image.txt übereinstimmen.
# Das fertige Image trägt die Pipeline in k8s/n8n/values.yaml ein.

ARG N8N_BASE=docker.io/n8nio/n8n:3.5.5@sha256:20463bad8ef47097b348600b0fdad221b45776ef355e490b4c12af74ced90e2d

# ---------------------------------------------------------------------------
# Eine Stufe, und das mit Absicht.
#
# Ein mehrstufiger Build trennt Bauen von Ausliefern: In der ersten Stufe
# stehen Compiler und Entwicklungspakete, in die zweite kommt nur das
# Ergebnis. Das lohnt sich, wenn es etwas zu übersetzen gibt. Bei uns gibt es
# das nicht, n8n liefert ein fertiges Image. Eine zweite Stufe würde nichts
# kleiner und nichts sicherer machen, sie wäre Dekoration.
#
# Sobald wir eigene Nodes haben, ändert sich das. Dann sieht es so aus, und
# nur das Ergebnis landet im Image:
#
#   FROM node:22-alpine AS build
#   WORKDIR /src
#   COPY custom-nodes/package*.json ./
#   RUN npm ci
#   COPY custom-nodes/ ./
#   RUN npm run build && npm prune --omit=dev
#
#   FROM ${N8N_BASE}
#   COPY --from=build --chown=node:node /src/dist /home/node/.n8n/custom
#   ENV N8N_CUSTOM_EXTENSIONS=/home/node/.n8n/custom
# ---------------------------------------------------------------------------

FROM ${N8N_BASE}

# Verknüpft das Image in der Registry mit diesem Repo.
LABEL org.opencontainers.image.source="https://github.com/freshesfaultier/cloud-services-n8n" \
      org.opencontainers.image.description="n8n für ExampleORG, Basis-Image per Digest gepinnt" \
      org.opencontainers.image.vendor="Gruppe 8, Cloud Services, HS Fulda"

# Kein HEALTHCHECK: Kubernetes nutzt ihn nicht, dort zählen die Probes aus
# k8s/n8n/templates/n8n-deployment.yaml. Für Compose steht die Prüfung in
# docker-compose.yml, damit beide Welten dieselbe Stelle abfragen.
