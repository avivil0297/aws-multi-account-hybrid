# DR site image (R&D 7): the SAME static site as the primary region, served by nginx in
# "backup mode". No API, no database: /api/* answers 503 and app.js switches to offline
# mode (playing works, cloud saves + leaderboard are disabled).
# Build context = app/retro-site (so site/ is shared with the primary):
#   docker build -f dr/Dockerfile app/retro-site
FROM nginxinc/nginx-unprivileged:stable-alpine

# openssl only to make the self-signed cert for the ALB -> task hop at start-up
USER root
RUN apk add --no-cache openssl \
 && rm -f /etc/nginx/conf.d/default.conf
COPY dr/nginx.conf /etc/nginx/nginx.conf
COPY --chmod=755 dr/10-selfsigned-cert.sh /docker-entrypoint.d/10-selfsigned-cert.sh
COPY site/ /usr/share/nginx/html/
RUN chmod -R a+rX /usr/share/nginx/html

# never root at run time (uid 101 = nginx in this image)
USER 101
EXPOSE 8443
