{{- define "mimir-monolithic.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "mimir-monolithic.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "mimir-monolithic.labels" -}}
helm.sh/chart: {{ include "mimir-monolithic.name" . }}-{{ .Chart.Version | replace "+" "_" }}
{{ include "mimir-monolithic.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "mimir-monolithic.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mimir-monolithic.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "mimir-monolithic.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "mimir-monolithic.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "mimir-monolithic.config" -}}
{{- $baseConfig := tpl (.Values.mimir.config | default "") . | fromYaml -}}
{{- $userConfig := .Values.mimir.structuredConfig | default dict -}}
{{- mergeOverwrite $baseConfig $userConfig | toYaml }}
{{- end }}
