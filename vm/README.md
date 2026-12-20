# Stage 1 - Virtual machine

PassCheck on a Linux VM: **Nginx (:80) -> Gunicorn (systemd, 127.0.0.1:8000) -> PostgreSQL (local)**.
The page must open from the **host browser** through Nginx.

> Status: written for the team's VM. Items marked `[verify]` have to be confirmed on the machine and the
> result recorded in the report (evidence E1-01 to E1-04).

## Quick way (repeatable)

```bash
cd <project folder>
bash vm/setup.sh
```

The script installs the packages, creates the Python environment and runs the 18 unit tests, creates the
database user and database (the password is typed at the prompt), loads `db/init.sql`, writes
`/etc/passcheck.env` (root, mode 600), creates the `passcheck` systemd service and the Nginx site, then checks
`/ready`. It can be run again safely.

## Manual steps (what the script does, one by one)

| # | Command | Why |
|---|---|---|
| 1 | `sudo apt update && sudo apt install -y python3-venv python3-pip nginx postgresql curl` | runtime, reverse proxy, database |
| 2 | `python3 -m venv .venv && source .venv/bin/activate && pip install -r app/requirements-dev.txt` | isolated Python environment |
| 3 | `cd app && python -m pytest -q` | expect `18 passed` |
| 4 | `sudo -u postgres psql -c "CREATE USER passcheck WITH PASSWORD '<secret>';" -c "CREATE DATABASE passcheck OWNER passcheck;"` | database user and database |
| 5 | `psql -h localhost -U passcheck -d passcheck -f db/init.sql` | creates the `stats` table |
| 6 | `sudo nano /etc/passcheck.env` then `sudo chmod 600 /etc/passcheck.env` | secrets outside the project |
| 7 | `sudo nano /etc/systemd/system/passcheck.service` then `sudo systemctl daemon-reload && sudo systemctl enable --now passcheck` | Gunicorn as a service |
| 8 | `sudo nano /etc/nginx/sites-available/passcheck`, link it into `sites-enabled`, `sudo nginx -t && sudo systemctl restart nginx` | Nginx on port 80 |
| 9 | `curl -s localhost/ready` and open `http://<vm-ip>` from the host | verify |

`/etc/passcheck.env`
```
ENV_NAME=vm
DB_HOST=localhost
DB_PORT=5432
DB_NAME=passcheck
DB_USER=passcheck
DB_PASSWORD=<secret>
```

`/etc/systemd/system/passcheck.service`
```ini
[Unit]
Description=PassCheck (Gunicorn)
After=network.target postgresql.service

[Service]
User=<your user>
WorkingDirectory=<project>/app
EnvironmentFile=/etc/passcheck.env
ExecStart=<project>/.venv/bin/gunicorn --bind 127.0.0.1:8000 app:app
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

`/etc/nginx/sites-available/passcheck`
```nginx
server {
    listen 80 default_server;
    server_name _;
    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```
Remove the default site: `sudo rm -f /etc/nginx/sites-enabled/default`.

## Verification checklist (evidence for the report)

| Evidence | What to show | Command |
|---|---|---|
| E1-01 | 18 unit tests pass | `cd app && python -m pytest -q` |
| E1-02 | Page opens in the host browser on port 80 (no `:8000`), footer shows `Environment: vm` | `hostname -I` |
| E1-03 | Both services active, and the page still opens after a reboot | `sudo reboot`, then `systemctl status passcheck nginx --no-pager` |
| E1-04 | Statistics rows with `env = vm` | `sudo -u postgres psql -d passcheck -c "SELECT * FROM stats;"` |

Also check, and record: `curl -s localhost/ready` returns `"database":"ok"`.

## Troubleshooting

| Symptom                                | Likely cause                                                 | Fix                                                                                |
| -------------------------------------- | ------------------------------------------------------------ | ---------------------------------------------------------------------------------- |
| Nginx shows the default "Welcome" page | default site still enabled                                   | `sudo rm -f /etc/nginx/sites-enabled/default && sudo systemctl restart nginx`      |
| `502 Bad Gateway`                      | Gunicorn not running                                         | `systemctl status passcheck`, `journalctl -u passcheck -n 30 --no-pager`           |
| `address already in use` on 8000       | the Docker stack (Stage 2) is up                             | stop it: `docker compose --env-file docker/.env -f docker/docker-compose.yml down` |
| `/ready` says database error           | wrong password in `/etc/passcheck.env` or PostgreSQL stopped | `sudo systemctl status postgresql`; re-run `bash vm/setup.sh`                      |
| Host browser cannot reach the VM       | VM network adapter                                           | use NAT or bridged in VMware and check `hostname -I`                               |
| Platform                               | the brief names kali on VirtualBox                           | confirm with the TA what is accepted                                               |
