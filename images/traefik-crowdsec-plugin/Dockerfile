# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# CrowdSec bouncer plugin source for Traefik's experimental.localPlugins (ADR-079).
# An initContainer copies /plugins-local into an emptyDir, so Traefik never
# downloads the plugin at start.
FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS source

# Renovate bumps both lines together (customManagers in renovate.json).
# renovate: datasource=github-tags depName=maxlerebourg/crowdsec-bouncer-traefik-plugin
ARG PLUGIN_VERSION=v1.8.2
ARG PLUGIN_COMMIT=b0431e2e530cadd629583288909b462c8a6e9669

RUN apk add --no-cache git \
    && git clone --depth 1 --branch "${PLUGIN_VERSION}" \
       https://github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin.git /src \
    && test "$(git -C /src rev-parse HEAD)" = "${PLUGIN_COMMIT}" \
    && test -f /src/.traefik.yml \
    && rm -rf /src/.git

# busybox rather than scratch: the initContainer needs cp.
FROM busybox:1.38.0@sha256:a46257e06c82ad85242d0d38077d0a52d9896389ca60a1a59d3463db586e5fa4

COPY --from=source /src /plugins-local/src/github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin

USER 65534:65534
