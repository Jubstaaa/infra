# Host scripts

The host layout, the host's own configuration in `host/` and the scheduled jobs. Commands below run as root on the host (`ssh ilker@host`, then `sudo -i`; root cannot log in over SSH) from a checkout of the repository root. How a push deploys is in the [root README](../README.md#deployment).

## Host layout

```
/opt/<stack>/                  root:deploy 0750
  docker-compose.yml           deploy:deploy 0644, written by the deploy, never edit by hand
  .env                         root:deploy 0640, rendered by infisical-agent, never in git
  ...                          data and helper files, never touched by the deploy
/usr/local/bin/app-snapshot    copy of scripts/app-snapshot.sh, root 0755, installed by hand
```

The deploy runs `docker compose --project-directory /opt/<stack>`, so project and volume names are the ones a hand-run `docker compose` in that directory produces.

`app-snapshot` is installed by hand, deliberately not by a deploy, because `deploy` runs it as root through `host/etc/sudoers.d/app-snapshot`. After a pull request changes it, reinstall it from `main` (`install -m 0755 scripts/app-snapshot.sh /usr/local/bin/app-snapshot`) and check with `cmp`. The host needs `sqlite3` and `setpriv` for it.

## Host configuration

`host/` holds the host's own configuration at its path on the host: `host/etc/ssh/sshd_config.d/00-hardening.conf` is `/etc/ssh/sshd_config.d/00-hardening.conf`. It covers the infisical-agent config, templates and unit, `env-reload`, the scheduled jobs (their systemd units and scripts), the host deploy lock file, sshd, fail2ban, ufw, Docker's `daemon.json`, the swap file unit with `vm.swappiness`, and `authorized_keys`. No file holds a secret: templates name Infisical keys, and `authorized_keys` holds public keys. The address the failed-job mail comes from and the SMTP login live in Infisical, because this repository is public.

Nothing installs these files. A change is a pull request, and after the merge it is installed by hand, then reloaded:

```
install -m 0644 host/etc/ssh/sshd_config.d/00-hardening.conf /etc/ssh/sshd_config.d/ && rm -f /etc/ssh/sshd_config.d/99-hardening.conf && sshd -t && systemctl reload ssh
```

The deploy lock file:

```
install -m 0644 host/etc/tmpfiles.d/kamal-deploy-lock.conf /etc/tmpfiles.d/ && systemd-tmpfiles --create kamal-deploy-lock.conf
```

The directory that holds the restic credentials:

```
install -m 0644 host/etc/tmpfiles.d/restic.conf /etc/tmpfiles.d/ && systemd-tmpfiles --create restic.conf
```

The directory Alloy's textfile collector reads, where the restic jobs write their last success time:

```
install -m 0644 host/etc/tmpfiles.d/node-exporter-textfile.conf /etc/tmpfiles.d/ && systemd-tmpfiles --create node-exporter-textfile.conf
```

Swap: a 2 GB `/swapfile`, activated by `swapfile.swap` instead of an `/etc/fstab` line, with `vm.swappiness` 10 so the kernel drops page cache before it swaps out the apps. On a new host, create the file first (`fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile`), then:

```
install -m 0644 host/etc/sysctl.d/60-swap.conf /etc/sysctl.d/ && sysctl --system
install -m 0644 host/etc/systemd/system/swapfile.swap /etc/systemd/system/ && systemctl daemon-reload && systemctl enable --now swapfile.swap
```

`host-drift.timer` compares the host with `host/` on `main` every morning, and the script installed by hand (`scripts/installed-copies.txt`: `app-snapshot`) with its copy. It lists files that differ, are missing, or sit unlisted in a managed directory (the infisical-agent templates), by name only, and fails, so a hand edit on the host or an install that was forgotten shows up as a failed job and a mail.

### Host deploy lock

Everything that pulls, recreates or prunes containers holds `flock` on `/run/lock/kamal-deploy.lock`, so only one of them runs at a time: every Kamal deploy and the stacks deploy (the `kamal` and `host-lock` actions of deploy-actions), `image-prune` (its unit) and `env-reload` (its infisical-agent command). The file belongs to root with mode 0644, created at boot by `kamal-deploy-lock.conf`: with `fs.protected_regular` a file owned by `deploy` could not be opened by root's `flock`, while root's file can be opened by `deploy`.

## Scheduled jobs

systemd timers on the host run the host's jobs. Each unit and script is in `host/` at its path on the host; the timers carry the `Europe/Istanbul` zone (the host clock is UTC) and `Persistent=true`, so a run missed while the host was down starts at boot.

| Timer | When (Istanbul) | What |
| --- | --- | --- |
| `restic-backup` | daily 06:45 | SQLite snapshots of the databases listed in `host/etc/restic/databases`, and `/opt` into the restic repository `s3:https://fra1.digitaloceanspaces.com/ilkerbalcilar-backups/restic` (restic's own S3 backend on DigitalOcean Spaces), checked for the irreplaceable files after every run. It fails before the upload when a `*.db` file under `/opt` is not listed, because the backup excludes live database files and only carries the listed snapshots. It never deletes snapshots: the `restic prune` workflow does. Log: `/var/log/restic-backup.log` |
| `restic-restore-test` | 1st of the month 07:15 | `restic check` reading a tenth of the data, then the latest databases and `acw/.env` restored into a scratch directory and verified |
| `image-prune` | Sundays 05:40 | dangling layers and third-party images no container uses. The apps' images stay with Kamal, which keeps the rollback image; `docker image prune -a` would remove it |
| `host-drift` | daily 07:30 | the check above |
| `bishy-dev-watch` | every 5 minutes | as `deploy`, compares the commit label of `ghcr.io/bishydevelopment/bishybackend:develop` with the running `bishy-api-dev` container and, when they differ, dispatches the `bishy-api-dev` workflow with `GH_DISPATCH_TOKEN` once per commit (the last one is in `/var/lib/bishy-dev-watch/dispatched`). It reads `ghcr.io` with its own login in `/var/lib/bishy-dev-watch/docker` (`DOCKER_CONFIG`), which every run of that workflow refreshes; the login in `/home/deploy/.docker` belongs to whichever app deployed last. On a new host, start the workflow once by hand after the first tick has created the directory. Without `GH_DISPATCH_TOKEN` it logs a line and does nothing |
| `brief-weekly` | Tuesdays 09:17 | dispatches `weekly.yml` of `Jubstaaa/brief` with `GH_DISPATCH_TOKEN`; the digest window ends at Tuesday 09:00. Without the token, or when GitHub refuses the dispatch, it fails and mails; once that is fixed, `systemctl start brief-weekly.service` starts the missed week |

GitHub runs this account's scheduled workflows hours late and drops most frequent ones, so nothing that must run on time is a workflow `schedule`.

The retention runs off the host: the `restic prune` workflow (`.github/workflows/restic-prune.yml`) runs `restic forget --prune` on its Sunday 14:00 Istanbul schedule, which GitHub may start many hours late, keeping 30 daily and 12 monthly snapshots, with its own Spaces key from the `Backups` environment. The host key never has to forget or prune. The `restic copy` workflow (`.github/workflows/restic-copy.yml`), scheduled two hours later, copies the new snapshots into a second repository, `s3:https://ams3.digitaloceanspaces.com/ilkerbalcilar-backups-copy/restic`, in another region, applies the same retention there and runs `restic check`. GitHub delays the two schedules independently, so a copy can start before that week's prune; it applies the retention to the copy itself, so the order changes nothing that matters. Its key also needs write access to the first bucket, because restic writes a lock file even to read; the host key cannot reach the copy. The copy bucket keeps object versions, and a lifecycle rule drops replaced or deleted versions after 30 days, so even a deletion through the copy key can be undone for 30 days.

Every job service has `OnFailure=notify-failure@%n.service`, which mails the unit's status and last 60 log lines to `NOTIFY_EMAIL` through Brevo SMTP with curl. The SMTP login, the sender and the recipient come from `/etc/host-jobs.env`, rendered by infisical-agent (`jobs.tpl`). `bishy-dev-watch` mails at most once in 6 hours (`notify-failure@bishy-dev-watch.service.service.d/limit.conf`), because it runs every 5 minutes. A timer that never fires sends nothing: `systemctl list-timers` shows the last and next runs.

Install or update, as root from a checkout of `main`:

```
install -D -m 0644 host/etc/restic/databases /etc/restic/databases
install -m 0755 host/usr/local/bin/{restic-backup,restic-restore-test,image-prune,host-drift,notify-failure,bishy-dev-watch,brief-weekly} /usr/local/bin/
install -m 0644 host/etc/systemd/system/*.{service,timer} /etc/systemd/system/
install -D -m 0644 {host,}/etc/systemd/system/notify-failure@bishy-dev-watch.service.service.d/limit.conf
systemctl daemon-reload
systemctl enable --now restic-backup.timer restic-restore-test.timer image-prune.timer host-drift.timer bishy-dev-watch.timer brief-weekly.timer
```

After a successful run, `restic-backup` and `restic-restore-test` write `restic_job_last_success_timestamp_seconds{unit="<job>"}` to `/var/lib/node_exporter/textfile_collector/<job>.prom`; Alloy sends it to Grafana Cloud, where the alerts "Restic backup stale" (older than 26 hours, or missing) and "Restic restore test stale" (older than 32 days) mail the owner, so a job that stops running is noticed, not only one that fails.

Run one by hand with `systemctl start <job>.service` (it waits until the job ends) and read it with `journalctl -u <job>.service`.

Everything a restore needs is in Infisical `droplet-deploy` / `prod` / `/backups`: `RESTIC_PASSWORD` and the host's Spaces key pair `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`, a limited key with Read/Write/Delete on the `ilkerbalcilar-backups` bucket only. `restic.tpl` renders them to `/etc/restic/env` in `/etc/restic` (root 0700, from `host/etc/tmpfiles.d/restic.conf`: the agent writes the file 0644), which the backup and restore-test units load. A restore on the host:

```
set -a; . /etc/restic/env; set +a
restic -r s3:https://fra1.digitaloceanspaces.com/ilkerbalcilar-backups/restic restore latest --host ilkerbalcilar --tag nightly --target <dir>
```

On any other machine with Docker and the Infisical CLI (the droplet gone):

```
infisical run --env prod --path /backups --projectId 6dfca7ee-531a-4c88-859b-51cc45a74b59 -- \
    docker run --rm -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e RESTIC_REPOSITORY=s3:https://fra1.digitaloceanspaces.com/ilkerbalcilar-backups/restic \
    -v "$PWD/restore:/restore" restic/restic:0.18.1 restore latest --host ilkerbalcilar --tag nightly --target /restore
```
