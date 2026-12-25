# gomoku-edge: the edge proxy with its configuration, for hosts that run
# images only.  Compose mounts the same files into the image below instead.
#
#   docker build --file deploy/edge/Dockerfile --tag gomoku-edge .
#
# The same Caddy as in compose.yaml; scripts/check_release.sh compares them.
FROM caddy:2.11-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0
ARG REVISION=unknown
LABEL org.opencontainers.image.title="gomoku-edge" \
      org.opencontainers.image.source="https://github.com/dominik-skorka/gomoku-deploy" \
      org.opencontainers.image.revision="${REVISION}"
# The updates of the system since the base image, whose newest version is often
# weeks old (actions/known-vulnerabilities).
RUN apk upgrade --no-cache
# The capability to open ports below 1024 is not needed, and a program that
# asks for one does not start on a host that grants none.
RUN setcap -r /usr/bin/caddy && chown -R 1000:1000 /data
COPY deploy/edge/Caddyfile /etc/caddy/Caddyfile
COPY config /srv/config
USER 1000:1000
EXPOSE 8080 8443
