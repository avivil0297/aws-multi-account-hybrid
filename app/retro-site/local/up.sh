#!/usr/bin/env bash
# Start the local stack. First run: makes random DB passwords (.env, .secrets/) and a local CA
# + MySQL server certificate (certs/). Nothing is printed; all of it is git-ignored.
set -euo pipefail
cd "$(dirname "$0")"
umask 077

if [ ! -f .env ]; then
  printf 'MYSQL_ROOT_PASSWORD=%s\nDB_PASSWORD=%s\n' "$(openssl rand -hex 24)" "$(openssl rand -hex 24)" > .env
fi
# shellcheck disable=SC1091
source .env

mkdir -p .secrets
[ -f .secrets/db.json ] || printf '{"username":"retro","password":"%s"}\n' "$DB_PASSWORD" > .secrets/db.json
chmod 644 .secrets/db.json   # read by the mock container (uid 1000); local test value only

if [ ! -f certs/mysql.crt ]; then
  mkdir -p certs
  openssl req -x509 -nodes -newkey rsa:2048 -days 365 -subj "/CN=retro-local-ca" \
    -keyout certs/ca.key -out certs/ca.crt 2>/dev/null
  openssl req -nodes -newkey rsa:2048 -subj "/CN=mysql" \
    -keyout certs/mysql.key -out certs/mysql.csr 2>/dev/null
  openssl x509 -req -in certs/mysql.csr -CA certs/ca.crt -CAkey certs/ca.key -CAcreateserial \
    -days 365 -extfile <(printf 'subjectAltName=DNS:mysql') -out certs/mysql.crt 2>/dev/null
  rm -f certs/mysql.csr
  chmod 644 certs/ca.crt certs/mysql.crt certs/mysql.key   # mysqld runs as uid 999 in the container
fi
chmod 755 certs .secrets   # umask 077 above would hide them from the container users

# The production nginx.conf, with only the local differences: plain HTTP on 8080 (the browser
# treats http://localhost as a secure context), the API in its own container.
mkdir -p .generated
sed -e 's/listen 443 ssl default_server;/listen 8080 default_server;/' \
    -e '/listen \[::\]:443 ssl default_server;/d' \
    -e '/ssl_/d' \
    -e 's/server 127.0.0.1:3000;/server api:3000;/' \
    ../deploy/nginx.conf > .generated/nginx.conf
chmod 644 .generated/nginx.conf

docker compose up -d --build
echo "waiting for the API..."
for i in $(seq 1 60); do
  if curl -fs http://127.0.0.1:8080/api/health >/dev/null 2>&1; then
    echo "up: http://localhost:8080"; exit 0
  fi
  sleep 2
done
echo "API not healthy yet, see: docker compose logs api"; exit 1
