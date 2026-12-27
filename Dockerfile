# StatsServiceBook — production image
# Runs all three data-source pipelines (Strava API, Strava scrape, HealthSync)
# under crond + lighttpd on Alpine Linux.
#
# Usage: see docker-compose.yml or https://github.com/raczeja/StatsServiceBook/wiki/Docker
FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

RUN apk add --no-cache \
    curl \
    jq \
    ca-certificates \
    lighttpd \
    msmtp \
    tzdata

# Shared library (sourced, not executed directly)
COPY strava-lib.sh               /usr/bin/strava-lib.sh

# Main executable scripts
COPY strava-leaderboard.sh       /usr/bin/strava-leaderboard
COPY strava-my-activities.sh     /usr/bin/strava-my-activities
COPY healthsync-activities.sh    /usr/bin/healthsync-activities
COPY strava-cron-guard.sh        /usr/bin/strava-cron-guard
COPY strava-email-monthly.sh     /usr/bin/strava-email-monthly
COPY strava-email-monthly.sh     /usr/bin/strava-email-weekly
COPY strava-email-monthly.sh     /usr/bin/strava-email-yearly

# HTML helper scripts (sourced by main scripts, not run directly)
COPY strava-my-html-dashboard.sh /usr/bin/strava-my-html-dashboard.sh
COPY strava-my-html-detail.sh    /usr/bin/strava-my-html-detail.sh
COPY strava-my-html-bike.sh      /usr/bin/strava-my-html-bike.sh
COPY strava-my-html-stats.sh     /usr/bin/strava-my-html-stats.sh
COPY strava-my-html-year.sh      /usr/bin/strava-my-html-year.sh
COPY strava-my-html-heatmap.sh   /usr/bin/strava-my-html-heatmap.sh
COPY strava-my-html-data-quality.sh /usr/bin/strava-my-html-data-quality.sh
COPY strava-my-html-settings.sh  /usr/bin/strava-my-html-settings.sh
COPY strava-apply-paths.sh       /usr/bin/strava-apply-paths

# Logic helper scripts (sourced by main scripts, not run directly)
COPY strava-my-feed-api.sh        /usr/bin/strava-my-feed-api.sh
COPY strava-my-feed-scrape.sh     /usr/bin/strava-my-feed-scrape.sh
COPY strava-my-detail-backfill.sh /usr/bin/strava-my-detail-backfill.sh
COPY strava-my-bike-alert.sh      /usr/bin/strava-my-bike-alert.sh
COPY strava-render-pages.sh       /usr/bin/strava-render-pages.sh
COPY strava-leaderboard-html.sh   /usr/bin/strava-leaderboard-html.sh
COPY strava-offline.sh            /usr/bin/strava-offline.sh
COPY healthsync-fit-import.sh     /usr/bin/healthsync-fit-import.sh

# Config templates: the Settings page builds its form from these
COPY config.example             /usr/share/strava-config/config.example
COPY config-my.example          /usr/share/strava-config/config-my.example
COPY config-healthsync.example  /usr/share/strava-config/config-healthsync.example

# Docker-flavoured templates (paths pre-set to /data): seeded into /data/config on first start
COPY docker/strava-my-activities.conf.example   /usr/share/strava-config/docker/strava-my-activities.conf.example
COPY docker/strava-leaderboard.conf.example     /usr/share/strava-config/docker/strava-leaderboard.conf.example
COPY docker/healthsync-activities.conf.example  /usr/share/strava-config/docker/healthsync-activities.conf.example

# Sysupgrade self-heal (router-only; installed to /etc by install.sh)
COPY strava-restore.sh            /etc/strava-restore.sh

RUN chmod 0755 \
    /usr/bin/strava-leaderboard \
    /usr/bin/strava-my-activities \
    /usr/bin/healthsync-activities \
    /usr/bin/strava-cron-guard \
    /usr/bin/strava-email-monthly \
    /usr/bin/strava-email-weekly \
    /usr/bin/strava-email-yearly \
    /usr/bin/strava-apply-paths \
 && chmod 0644 \
    /usr/bin/strava-lib.sh \
    /usr/bin/strava-my-html-dashboard.sh \
    /usr/bin/strava-my-html-detail.sh \
    /usr/bin/strava-my-html-bike.sh \
    /usr/bin/strava-my-html-stats.sh \
    /usr/bin/strava-my-html-year.sh \
    /usr/bin/strava-my-html-heatmap.sh \
    /usr/bin/strava-my-html-data-quality.sh \
    /usr/bin/strava-my-html-settings.sh \
    /usr/bin/strava-my-feed-api.sh \
    /usr/bin/strava-my-feed-scrape.sh \
    /usr/bin/strava-my-detail-backfill.sh \
    /usr/bin/strava-my-bike-alert.sh \
    /usr/bin/strava-render-pages.sh \
    /usr/bin/strava-leaderboard-html.sh \
    /usr/bin/strava-offline.sh \
    /usr/bin/healthsync-fit-import.sh

COPY docker/lighttpd.conf /etc/lighttpd/lighttpd.conf
COPY docker/entrypoint.sh /entrypoint.sh
RUN chmod 0755 /entrypoint.sh

# /data holds all persistent state (token cache, activity store, bike-service data).
# Mount this as a named volume or host directory so data survives container restarts.
VOLUME ["/data"]

# Live configs live on the volume so the Settings page can edit them (atomic mv in the
# same directory). The entrypoint seeds them from the templates on first start.
ENV STRAVA_CONFIG=/data/config/strava-leaderboard.conf \
    STRAVA_LEADERBOARD_CONF=/data/config/strava-leaderboard.conf \
    STRAVA_MY_CONFIG=/data/config/strava-my-activities.conf \
    STRAVA_MY_CONF=/data/config/strava-my-activities.conf \
    HEALTHSYNC_CONFIG=/data/config/healthsync-activities.conf \
    HEALTHSYNC_CONF=/data/config/healthsync-activities.conf

LABEL org.opencontainers.image.title="StatsServiceBook" \
      org.opencontainers.image.source="https://github.com/raczeja/StatsServiceBook" \
      org.opencontainers.image.description="Activity stats + bike service tracker. After starting, open http://localhost/strava/me/settings.html (use the host port you mapped with -p)."

EXPOSE 80

HEALTHCHECK --interval=60s --timeout=5s --start-period=30s \
  CMD wget -q -O /dev/null http://127.0.0.1/strava/me/settings.html || exit 1

ENTRYPOINT ["/entrypoint.sh"]
