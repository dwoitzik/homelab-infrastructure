# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# CrowdSec bouncer plugin source for Traefik's experimental.localPlugins (ADR-079).
# An initContainer copies /plugins-local into an emptyDir, so Traefik never
# downloads the plugin at start.
FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS source

# Renovate bumps both lines together (customManagers in renovate.json).
# renovate: datasource=github-tags depName=maxlerebourg/crowdsec-bouncer-traefik-plugin
ARG PLUGIN_VERSION=v1.8.5
ARG PLUGIN_COMMIT=b520a677295f91e132c537ed3fad551465acebe0

RUN apk add --no-cache git \
    && git clone --depth 1 --branch "${PLUGIN_VERSION}" \
       https://github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin.git /src \
    && test "$(git -C /src rev-parse HEAD)" = "${PLUGIN_COMMIT}" \
    && test -f /src/.traefik.yml \
    && rm -rf /src/.git

# busybox rather than scratch: the initContainer needs cp.
FROM busybox:1.38.0@sha256:850f8d5ddea5167d5818f023fbbf809d9dcffc9d3c844e597e26b27b401ab7d5

COPY --from=source /src /plugins-local/src/github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin

USER 65534:65534
