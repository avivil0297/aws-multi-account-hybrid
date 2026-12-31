#!/bin/sh
# Runs at every container start (nginx image entrypoint hook), as the unprivileged user.
# A fresh self-signed key per task, never baked into the image. The ALB encrypts to the
# task (CISO 5) but does not validate target certificates, so self-signed is enough.
set -eu
mkdir -p /tmp/tls
openssl req -x509 -nodes -newkey rsa:2048 -days 30 \
  -subj "/CN=dr.lovely.internal" \
  -keyout /tmp/tls/server.key -out /tmp/tls/server.crt 2>/dev/null
chmod 600 /tmp/tls/server.key
