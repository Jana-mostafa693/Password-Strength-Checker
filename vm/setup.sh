#!/usr/bin/env bash
# Stage 1 - PassCheck on a Linux VM:  Nginx (:80)  ->  Gunicorn (systemd, 127.0.0.1:8000)  ->  PostgreSQL (local)
#
# Usage:   bash vm/setup.sh          (run as a normal user that has sudo, NOT as root)
# Safe to run again: every step checks what already exists.
# The database password is typed at the prompt. It is written only to /etc/passcheck.env (root, mode 600).
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then echo "Run this as a normal user (it calls sudo where needed)."; exit 1; fi

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$PROJECT_DIR/app"
RUN_USER="$(id -un)"
SERVICE="passcheck"
ENV_FILE="/etc/passcheck.env"

echo "Project dir : $PROJECT_DIR"
echo "Service user: $RUN_USER"
[ -f "$APP_DIR/app.py" ] || { echo "app/app.py not found under $PROJECT_DIR"; exit 1; }

# Port 8000 must be free (Stage 2 publishes the same port; stop that stack first).
if ss -ltn '( sport = :8000 )' | grep -q LISTEN && ! systemctl is-active --quiet "$SERVICE"; then
  echo "Port 8000 is busy. If the Docker stack is running, stop it first (docker compose ... down)."; exit 1
fi

echo "== 1/7 Packages"
sudo apt-get update
sudo apt-get install -y python3-venv python3-pip nginx postgresql curl

echo "== 2/7 Python environment and unit tests"
python3 -m venv "$PROJECT_DIR/.venv"
"$PROJECT_DIR/.venv/bin/pip" install --quiet --upgrade pip
"$PROJECT_DIR/.venv/bin/pip" install --quiet -r "$APP_DIR/requirements-dev.txt"
( cd "$APP_DIR" && "$PROJECT_DIR/.venv/bin/python" -m pytest -q )

echo "== 3/7 Database user and database"
sudo systemctl enable --now postgresql
# A fresh Kali image ships a pre-built cluster. If apt upgraded glibc, PostgreSQL refuses to create databases until the
# stored collation version is refreshed (safe here: the cluster is brand new and empty).
( cd /tmp && sudo -u postgres psql -d template1 -c "ALTER DATABASE template1 REFRESH COLLATION VERSION;" >/dev/null 2>&1 || true )
( cd /tmp && sudo -u postgres psql -d postgres -c "ALTER DATABASE postgres REFRESH COLLATION VERSION;" >/dev/null 2>&1 || true )
read -rsp "Choose the database password for user 'passcheck': " DB_PASS; echo
if [[ ! "$DB_PASS" =~ ^[A-Za-z0-9._@%+=:,-]+$ ]]; then
  echo "Use only letters, digits and . _ @ % + = : , -   (no spaces or quotes)."; exit 1
fi
pushd /tmp >/dev/null
sudo -u postgres psql -v ON_ERROR_STOP=1 -v pw="$DB_PASS" <<'SQL'
SELECT format('CREATE ROLE passcheck LOGIN PASSWORD %L', :'pw')
  WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'passcheck') \gexec
ALTER ROLE passcheck WITH PASSWORD :'pw';
SELECT 'CREATE DATABASE passcheck OWNER passcheck'
  WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = 'passcheck') \gexec
SQL
popd >/dev/null

echo "== 4/7 Schema (db/init.sql)"
PGPASSWORD="$DB_PASS" psql -h localhost -U passcheck -d passcheck -v ON_ERROR_STOP=1 -f "$PROJECT_DIR/db/init.sql"

echo "== 5/7 Secrets file $ENV_FILE (root, mode 600)"
sudo install -m 600 -o root -g root /dev/null "$ENV_FILE"
sudo tee "$ENV_FILE" >/dev/null <<EOT
ENV_NAME=vm
DB_HOST=localhost
DB_PORT=5432
DB_NAME=passcheck
DB_USER=passcheck
DB_PASSWORD=$DB_PASS
EOT
unset DB_PASS

echo "== 6/7 systemd service"
sudo tee "/etc/systemd/system/$SERVICE.service" >/dev/null <<EOT
[Unit]
Description=PassCheck (Gunicorn)
After=network.target postgresql.service

[Service]
User=$RUN_USER
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
ExecStart=$PROJECT_DIR/.venv/bin/gunicorn --bind 127.0.0.1:8000 app:app
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOT
sudo systemctl daemon-reload
sudo systemctl enable "$SERVICE"
sudo systemctl restart "$SERVICE"

echo "== 7/7 Nginx reverse proxy on port 80"
sudo tee "/etc/nginx/sites-available/$SERVICE" >/dev/null <<'EOT'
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
EOT
sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -sf "/etc/nginx/sites-available/$SERVICE" "/etc/nginx/sites-enabled/$SERVICE"
sudo nginx -t
sudo systemctl enable nginx
sudo systemctl restart nginx

echo "== Check"
for i in $(seq 1 30); do
  if curl -sf http://localhost/ready >/dev/null; then break; fi
  sleep 1
done
curl -s http://localhost/ready || true; echo
echo "Open from the host browser:  http://$(hostname -I | awk '{print $1}')"
