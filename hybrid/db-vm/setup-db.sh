#!/usr/bin/env bash
# Stage 4 - the DATABASE VM (Linux Mint / Ubuntu / Debian): PostgreSQL that the Kubernetes Pods can reach.
#
# Usage:  bash setup-db.sh [allowed-network]        e.g.  bash setup-db.sh 192.168.91.0/24
#   allowed-network = who may connect to the database. Default: the VM's own /24 network.
# Safe to run again. The password is typed at the prompt and is never written in any file of the repository.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then echo "Run this as a normal user (it calls sudo where needed)."; exit 1; fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SQL="$HERE/init.sql"
[ -f "$SQL" ] || { echo "init.sql not found next to this script."; exit 1; }

ALLOW="${1:-}"
if [ -z "$ALLOW" ]; then
  IFACE_ADDR="$(ip -4 -o addr show scope global | awk '{print $4}' | head -1)"
  ALLOW="$(python3 -c 'import ipaddress,sys; print(ipaddress.ip_interface(sys.argv[1]).network)' "$IFACE_ADDR")"
fi
echo "Connections will be allowed from: $ALLOW"

echo "== 1/5 Install PostgreSQL (apt update only; a full upgrade is not needed)"
sudo apt-get update
sudo apt-get install -y postgresql

echo "== 2/5 Database user and database"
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

echo "== 3/5 Schema"
PGPASSWORD="$DB_PASS" psql -h localhost -U passcheck -d passcheck -v ON_ERROR_STOP=1 -f "$SQL"
unset DB_PASS

echo "== 4/5 Listen on the network and allow only $ALLOW"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "ALTER SYSTEM SET listen_addresses = '*';"
HBA="$(sudo -u postgres psql -tAc 'SHOW hba_file;')"
LINE="host    passcheck    passcheck    $ALLOW    scram-sha-256"
if ! sudo grep -qxF "$LINE" "$HBA"; then echo "$LINE" | sudo tee -a "$HBA" >/dev/null; fi
popd >/dev/null
sudo systemctl restart postgresql
if command -v ufw >/dev/null 2>&1 && sudo ufw status | grep -q "Status: active"; then
  sudo ufw allow from "$ALLOW" to any port 5432 proto tcp
fi

echo "== 5/5 Check"
sleep 2
ss -ltn | grep ':5432 ' || echo "WARNING: nothing is listening on 5432"
echo "Database VM address (use it in hybrid/00-vm-db.yaml):  $(hostname -I | awk '{print $1}')"
