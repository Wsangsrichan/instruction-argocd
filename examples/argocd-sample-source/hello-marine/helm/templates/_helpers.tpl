{{/*
Expand the name of the chart.
*/}}
{{- define "hello-marine.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "hello-marine.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "hello-marine.labels" -}}
helm.sh/chart: {{ include "hello-marine.name" . }}-{{ .Chart.Version | replace "+" "_" }}
{{ include "hello-marine.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: marine-ecosystem
{{- end }}

{{/*
Selector labels
*/}}
{{- define "hello-marine.selectorLabels" -}}
app.kubernetes.io/name: {{ include "hello-marine.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app: hello-marine
environment: {{ .Values.env.APP_ENV | default "development" }}
{{- end }}
