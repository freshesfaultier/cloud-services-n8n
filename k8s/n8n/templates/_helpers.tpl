{{/*
Gemeinsame Bausteine für alle Vorlagen. Eine Datei mit _ am Anfang rendert
Helm nicht als eigenes Manifest, sie liefert nur die Bausteine.
*/}}

{{/*
Labels für alle Objekte. Die Namen folgen den Empfehlungen von Kubernetes
(app.kubernetes.io/...), dann verstehen auch fremde Werkzeuge wie Grafana
oder kubectl-Filter, was zusammengehört.
*/}}
{{- define "n8n.labels" -}}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/part-of: n8n
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Alle Labels für die Objekte von PostgreSQL: die gemeinsamen plus den Namen
der Komponente.
*/}}
{{- define "n8n.postgres.labels" -}}
{{ include "n8n.labels" . }}
app.kubernetes.io/name: postgres
{{- end }}

{{/*
Alle Labels für die Objekte von n8n selbst.
*/}}
{{- define "n8n.main.labels" -}}
{{ include "n8n.labels" . }}
app.kubernetes.io/name: n8n
app.kubernetes.io/version: {{ .Values.n8n.image.tag | quote }}
{{- end }}

{{/*
Labels, an denen das Deployment (und später der Service) die Pods von n8n
erkennen. Ohne Version, denn der Selektor eines Deployments ist ebenfalls
unveränderlich.
*/}}
{{- define "n8n.main.selectorLabels" -}}
app.kubernetes.io/name: n8n
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Labels, an denen Service und StatefulSet die Pods von PostgreSQL erkennen.
Der Selektor eines StatefulSets lässt sich nachträglich nicht ändern, deshalb
nur Labels, die stabil bleiben (keine Versionen).
*/}}
{{- define "n8n.postgres.selectorLabels" -}}
app.kubernetes.io/name: postgres
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}
