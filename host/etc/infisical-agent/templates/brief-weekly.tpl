{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/jobs" -}}
{{- range . }}{{ if eq .Key "GH_DISPATCH_TOKEN" }}GH_DISPATCH_TOKEN='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
