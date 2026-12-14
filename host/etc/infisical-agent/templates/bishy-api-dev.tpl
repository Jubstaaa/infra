{{- with listSecrets "a6e3e01f-b383-4968-a5de-09e7f5d5b6e7" "dev" "/api" -}}
{{- range . }}{{ .Key }}='{{ .Value }}'{{ "\n" }}{{ end -}}
{{- end -}}
{{- with getSecretByName "a6e3e01f-b383-4968-a5de-09e7f5d5b6e7" "dev" "/stores" "POSTGRES_PASSWORD" -}}
ConnectionStrings__DefaultPostgreSqlDatabaseConnection='Host=bishy-dev-postgres;Port=5432;Database=bishy;Username=bishy;Password={{ .Value }};Maximum Pool Size=15'
ConnectionStrings__LogPostgreSqlDatabaseConnection='Host=bishy-dev-postgres;Port=5432;Database=bishy;Username=bishy;Password={{ .Value }};Search Path=logs;Maximum Pool Size=3'
{{ end -}}
{{- with getSecretByName "a6e3e01f-b383-4968-a5de-09e7f5d5b6e7" "dev" "/stores" "VALKEY_PASSWORD" -}}
Redis__Host='bishy-dev-valkey:6379'
Redis__Password='{{ .Value }}'
{{ end -}}
