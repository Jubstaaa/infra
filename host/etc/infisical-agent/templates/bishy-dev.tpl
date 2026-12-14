{{- with listSecrets "a6e3e01f-b383-4968-a5de-09e7f5d5b6e7" "dev" "/stores" -}}
{{- range . }}{{ if or (eq .Key "POSTGRES_PASSWORD") (eq .Key "VALKEY_PASSWORD") (eq .Key "TUNNEL_TOKEN") }}{{ .Key }}={{ .Value }}{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
