{{- with listSecrets "6dfca7ee-531a-4c88-859b-51cc45a74b59" "prod" "/backups" -}}
{{- range . }}{{ if eq .Key "RESTIC_PASSWORD" }}RESTIC_PASSWORD='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "AWS_ACCESS_KEY_ID" }}AWS_ACCESS_KEY_ID='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- range . }}{{ if eq .Key "AWS_SECRET_ACCESS_KEY" }}AWS_SECRET_ACCESS_KEY='{{ .Value }}'{{ "\n" }}{{ end }}{{ end -}}
{{- end -}}
