{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/alloy" }}
{{- range . }}
{{ .Key }}={{ .Value }}
{{- end }}
{{- end }}
