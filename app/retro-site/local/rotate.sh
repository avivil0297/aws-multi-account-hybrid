#!/usr/bin/env bash
# R&D 10 drill: rotate the DB password while the app is running, like Secrets Manager does.
# 1) new password in MySQL, 2) new value in the (mock) secret. The API's next query fails
# with ER_ACCESS_DENIED, it re-reads the secret and retries (db.js). Nothing is printed.
set -euo pipefail
cd "$(dirname "$0")"
source .env
NEW=$(openssl rand -hex 24)
printf "ALTER USER 'retro'@'%%' IDENTIFIED BY '%s';\n" "$NEW" | \
  docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql mysql -uroot
umask 077
printf '{"username":"retro","password":"%s"}\n' "$NEW" > .secrets/db.json
chmod 644 .secrets/db.json
sed -i "s/^DB_PASSWORD=.*/DB_PASSWORD=$NEW/" .env
echo "rotated. Check: curl -s http://127.0.0.1:8080/api/health ; docker compose logs api | tail"
