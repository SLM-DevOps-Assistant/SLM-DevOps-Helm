{{- define "slm-devops.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "slm-devops.labels" -}}
app.kubernetes.io/part-of: slm-devops-assistant
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
{{- end -}}

{{- define "slm-devops.image" -}}
{{- printf "%s/%s:%s" .registry .repository .tag -}}
{{- end -}}

