{{- define "svc.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "svc.labels" -}}
app.kubernetes.io/name: {{ include "svc.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: taborapp
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "svc.selectorLabels" -}}
app.kubernetes.io/name: {{ include "svc.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "svc.image" -}}
{{ .Values.global.imageRegistry }}{{ default (include "svc.name" .) .Values.image.repository }}:{{ default .Values.global.imageTag .Values.image.tag }}
{{- end -}}

{{- define "svc.secretName" -}}
{{- default (printf "%s-secrets" (include "svc.name" .)) .Values.existingSecret -}}
{{- end -}}

{{/* Settings every service needs; derived from global values so they are defined in one place. */}}
{{- define "svc.commonEnv" -}}
SERVICE_NAME: {{ include "svc.name" . | quote }}
PORT: {{ .Values.port | quote }}
OIDC_ISSUER_URL: {{ printf "%s/auth/realms/taborapp" .Values.global.publicUrl | quote }}
OIDC_INTERNAL_URL: "http://keycloak:8080/auth/realms/taborapp"
OIDC_AUDIENCE: "taborapp-api"
FEATURES_FILE: "/config/features.yaml"
MEMBER_SERVICE_URL: "http://member-service:8000"
PRODUCT_SERVICE_URL: "http://product-service:8000"
{{- end -}}
