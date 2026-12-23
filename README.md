# infra

The third-party stacks that run on the shared server under `/opt/<name>` (`stacks/`), and the server's own configuration (`host/`). Changes go through a pull request and a validation gate; a merge deploys the stacks. Nobody edits the compose files on the server. Our own apps and sites deploy with Kamal from their repositories.

## Getting started

Run the gate locally (needs Docker Compose, jq and shellcheck):

```
scripts/check.sh                       # resolve every stack, enforce the policy
scripts/test/policy.test.sh            # one fixture per policy rule
scripts/test/host-drift.test.sh        # the drift check against a local repository
scripts/test/image-prune.test.sh       # the image prune job against a fake docker
scripts/test/restic-backup.test.sh     # the backup and restore test against a fake restic
scripts/test/notify-failure.test.sh    # the failure mail against a fake curl
scripts/test/bishy-dev-watch.test.sh   # the bishy-api-dev deploy trigger against a fake docker and curl
scripts/test/brief-weekly.test.sh      # the weekly brief trigger against a fake curl
sudo bats scripts/test                 # env-reload and app-snapshot (need root, bats and sqlite3)
shellcheck -x scripts/*.sh scripts/test/*.sh host/usr/local/bin/*
```

CI runs the same steps, plus actionlint, yamllint, gitleaks over the full history, and the `doctor` workflow of deploy-actions (alint and zizmor).

## Usage

### Stack policy

`scripts/check.sh` resolves every stack with `docker compose config` and checks each service: published ports bound to `127.0.0.1`; no `privileged`; `security_opt` with `no-new-privileges:true`; no `network_mode: host`, `docker.sock` mount, `cap_add`, or `pid`/`ipc: host` unless listed in `scripts/policy-exceptions.txt`; images pinned by digest (`tag@sha256:...`) or a commit-SHA tag, never `latest`; `restart` and `mem_limit` set; no `.env`, `.pem` or `.key` committed. It also refuses a `host/home/ilker/.ssh/authorized_keys` without the owner key.

A service that really needs one of the excepted features gets one line in `scripts/policy-exceptions.txt` (`network-host`, `docker-sock`, `cap-add`, `pid-host` or `ipc-host`, then `<stack>/<service>`), for example `docker-sock alloy/alloy`; the pull request review is the approval.

### Add a stack

1. Create `stacks/<name>/docker-compose.yml` and `stacks/<name>/.env.example`. The example lists the keys of the host-only `.env` with placeholder values. Published ports bind to `127.0.0.1`, every service has a pinned tag, `restart` and `mem_limit`.
2. Run the gate locally: `scripts/check.sh`.
3. On the host, as root (`sudo -i` as `ilker`): `install -d -o root -g deploy -m 0750 /opt/<name>`, then `install -o deploy -g deploy -m 0644 /dev/null /opt/<name>/docker-compose.yml`. Add a template and an `infisical-agent` entry calling `env-reload <name>` in `host/`, and let the agent render `/opt/<name>/.env`.
4. Open a pull request. After the merge the deploy installs and starts it.

### Stacks

| Stack | What |
| --- | --- |
| `alloy` | Grafana Alloy: host metrics (`prometheus.exporter.unix`, including the restic jobs' last success time from its textfile collector), per-container CPU and memory (`prometheus.exporter.cadvisor`, `bishy-*` containers dropped) and every container's logs except the `bishy-*` ones, which are a client's and stay out of Grafana (label `service`, plus `app` and `env` from the container labels of those names), plus the `infisical-agent` unit's journal (`service="infisical-agent"`), to Grafana Cloud, config inline in the compose file. Keys from Infisical `droplet-deploy` / `prod` / `/alloy`. |
| `bishy-dev` | Backing services of the Bishy development API (`bishy-api-dev`): Postgres 17 (database `bishy`, schemas `public` and `logs`), Valkey 8 without persistence, and the Cloudflare Tunnel `bishy-dev-droplet` of the Bishy Cloudflare account, which forwards `test-api.bishy.com.tr` to `kamal-proxy` on the `kamal` network. Keys from Infisical `bishy-api` / `dev` / `/stores`. |
| `caddy` | TLS and reverse proxy for `acwistanbul.com`, whose DNS is not on Cloudflare. Notes are in `stacks/caddy/README.md`. |
| `cloudflared` | The Cloudflare Tunnel that is the only way in for every Cloudflare-proxied hostname on the droplet. Notes are in `stacks/cloudflared/README.md`. |

### Kamal apps

`acw` (acw-istanbul, private image), `brief` (brief, nginx), `hitslop` (tailwind-hitslop, nginx), `hono-telescope`, `pixelguess` (pixel-guess, nginx), `portfolio` (portfolio, nginx), `standup-mr` (remote connector), `statbox` and `yasinrofcanin` (yasin-rofcanin, nginx) deploy with Kamal from their own repositories as the `deploy` user (docker group, `restrict` key in `host/home/deploy/.ssh/authorized_keys`). kamal-proxy listens on `127.0.0.1:3100` and the Cloudflare Tunnel (stack `cloudflared`) forwards the app's hostname to it; only `acwistanbul.com`, whose DNS is not on Cloudflare, comes through Caddy (stack `caddy`).

All apps share one kamal-proxy. A newer Kamal refuses an older proxy and every deploy then fails with `kamal-proxy version ... is too old`: run `gh workflow run reboot-proxy.yml --repo Jubstaaa/infra`, then re-run the failed deploys. Every app behind the proxy is unreachable for a few seconds while it restarts.

`bishy-api-dev` and `bishy-api-dev-mock` are the exception: the development build of the Bishy API (a repository of another organization, github.com/BishyDevelopment/BishyBackend) and its WireMock provider mock. That repository builds both images on every push to `develop` into `ghcr.io/bishydevelopment/bishybackend{,-mock}`, tagged with the commit SHA and `develop`, using only its own `GITHUB_TOKEN`. The `bishy-api-dev` workflow here holds the deploy key: it reads the commit behind `:develop` and deploys the mock and then the API with the `kamal` action (`kamal/bishy-api-dev-mock.yml`, `kamal/bishy-api-dev.yml`), which does nothing when that commit already runs. So the droplet's deploy key never sits in the other organization's repository. The `bishy-dev-watch` timer on the host starts it (see [scripts/README.md](scripts/README.md#scheduled-jobs)); it has no `schedule`, and `gh workflow run bishy-api-dev.yml` starts it by hand. The API container sources `/run/secrets/app.env` and runs both EF Core migration bundles before it starts; its keys come from Infisical `bishy-api` / `dev` / `/api`, plus connection strings built from `/stores` (`bishy-api-dev.tpl`). It runs in 384 MB with workstation, non-concurrent GC (`DOTNET_gcServer=0`, `DOTNET_gcConcurrent=0`), `DOTNET_GCConserveMemory=7` and a GC heap cap of 70% of the limit (`DOTNET_GCHeapHardLimitPercent=0x46`); these apply to the migration bundles too, and a change to them deploys with the next `develop` image. The mock answers every provider call (`http://bishy-api-dev-mock:8080/<provider>`), and its request journal (`curl http://bishy-api-dev-mock:8080/__admin/requests` from a container on the `kamal` network) holds the e-mails and SMS the API sent, one-time codes included.

A Kamal app with secrets mounts `/opt/<app>/.env` read-only at `/run/secrets/app.env` and loads it at start. Its `infisical-agent` entry runs `env-reload <app> <uid>` with the uid the container runs as: the file then belongs to that uid with mode 0400, and a changed value restarts the app's running containers (`docker restart`, a few seconds of downtime) instead of recreating a compose stack. Without the uid, `env-reload` treats the name as a compose stack: the file becomes `root:deploy 0640` and the stack is recreated.

A Kamal app with SQLite databases is listed in `host/etc/restic/databases` for the nightly backup, and gets release snapshots from `app-snapshot` (`scripts/app-snapshot.sh`, installed as `/usr/local/bin/app-snapshot`), which the `deploy` user runs through the one rule in `host/etc/sudoers.d/app-snapshot`. It takes each snapshot as the database owner and checks it with `pragma integrity_check`: `snapshot <running-tag>` before a release, `restore <tag>` (refused while any container labelled `service=<app>` runs) and `prune` after a healthy release; the `kamal` action of deploy-actions calls it. The rule grants nothing `deploy` lacks, since its docker group is root-equivalent; it keeps the snapshot logic in one tested script on the host.

### Host and scheduled jobs

The host layout, the host configuration in `host/`, how it is installed, and the scheduled jobs (backups, restore test, image prune, drift check): [scripts/README.md](scripts/README.md).

## Deployment

Merges to `main` that change a file under `stacks/` deploy every stack, after the CI gate passed on the merged commit; other merges deploy nothing. The deploy runs as the `deploy` user, the one Kamal uses, with its own `restrict` key: for each stack it validates the compose file against the host's `.env` (`config -q`) and stages it in `~deploy/stacks-stage`. Then, while it holds the host deploy lock that every Kamal deploy takes (the `host-lock` action of deploy-actions), it writes every staged file to `/opt/<stack>/docker-compose.yml` and runs `up -d --wait` for every stack. A compose file therefore never changes, and a stack never pulls or starts, while an app deploy, an image prune or an `env-reload` holds the lock. A stack whose compose file changed is recreated (`--force-recreate`), because Compose does not count the content of inline `configs` (the Alloy config) as a change; an unchanged stack is not recreated. The run fails if a compose file does not validate on the host or a stack does not come up healthy within 180 seconds. The workflow runs only on pushes to `main` and on manual dispatch by the repository owner.

### Roll back

Revert the pull request. The merge of the revert deploys the previous compose file. To redeploy `main` as it is: `gh workflow run deploy.yml --repo Jubstaaa/infra`.

### Emergency (GitHub or the deploy path is down)

As root on the host (`sudo -i` as `ilker`), for one stack: edit `/opt/<stack>/docker-compose.yml`, then `docker compose --project-directory /opt/<stack> up -d --wait`. Then bring `main` to the same state through a pull request; the next deploy overwrites the file with the one from `main`.

### Secrets and settings

| Name | Where | What |
| --- | --- | --- |
| `STACKS_DEPLOY_HOST` | `Production` environment secret | Address of the host. |
| `STACKS_DEPLOY_KNOWN_HOSTS` | `Production` environment secret | Pinned host key for that address (`ssh-keyscan -t ed25519 <host>`, verified out of band). |
| `STACKS_DEPLOY_SSH_KEY` | `Production` environment secret | Private key of `gh-actions-infra-deploy`; the public half is in `host/home/deploy/.ssh/authorized_keys`. To rotate: add the new line, update the secret, deploy, remove the old line. |
| `BISHY_GHCR_TOKEN` | `Production` environment secret | Classic token of `jubstaaa` with only `read:packages`: reads the `ghcr.io/bishydevelopment` images for the `bishy-api-dev` workflow and is the registry password the host pulls them with. Every run of that workflow also logs `bishy-dev-watch` in with it, so after replacing the token start the workflow once by hand: until then the watcher cannot read the image and starts nothing. |
| per-stack keys | Infisical, rendered to `/opt/<stack>/.env` | Listed in each stack's `.env.example`. |
| `RESTIC_PASSWORD`, `RESTIC_PRUNE_ACCESS_KEY_ID`, `RESTIC_PRUNE_SECRET_ACCESS_KEY` | `Backups` environment secrets, restricted to `main` | The restic repository password and the prune job's own limited Spaces key (Read/Write/Delete on `ilkerbalcilar-backups`), used only by the `restic prune` workflow. |
| `RESTIC_COPY_ACCESS_KEY_ID`, `RESTIC_COPY_SECRET_ACCESS_KEY` | `Backups` environment secrets, restricted to `main` | The `restic copy` workflow's limited Spaces key: Read/Write/Delete on both `ilkerbalcilar-backups` (restic writes lock files even to read) and `ilkerbalcilar-backups-copy` (ams3, versioned, noncurrent versions expire after 30 days). |
| `GH_DISPATCH_TOKEN` | Infisical `droplet-deploy` / `prod` / `/jobs`, rendered to `/etc/bishy-dev-watch.env` by `bishy-dev-watch.tpl` | Fine-grained token of `jubstaaa` for `Jubstaaa/infra` and `Jubstaaa/brief`, with Actions read and write: lets `bishy-dev-watch` dispatch the `bishy-api-dev` workflow and `brief-weekly` dispatch `weekly.yml` of `Jubstaaa/brief`; both units read the same file. Expires 2027-12-14: create a new one before that date and replace the value. Without it `bishy-dev-watch` logs a line and does nothing, and `brief-weekly` fails and mails; with an expired one every dispatch fails and mails. |
| `SMTP_USER`, `SMTP_PASS`, `MAIL_FROM`, `NOTIFY_EMAIL` | Infisical `droplet-deploy` / `prod` / `/jobs`, rendered to `/etc/host-jobs.env` by `jobs.tpl` | Brevo SMTP login, sender and recipient of the failed-job mail. Used only on the host. |

## Security

- `.env` files are rendered on the host by `infisical-agent` and never leave the server.
- `deploy` is in the docker group, so its key is root-equivalent on the host, as every Kamal key is. The key lives only in the `Production` environment, which is restricted to `main`.

## License

[MIT](LICENSE)
