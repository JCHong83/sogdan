#!/bin/sh
# Runs before every Laravel container (api, queue, scheduler, reverb).
set -e

# The storage volume starts empty on a new server.
mkdir -p storage/app/private storage/app/public storage/logs \
  storage/framework/cache/data storage/framework/sessions storage/framework/views

# Cache config, routes, views and events from this container's environment.
php artisan optimize

# Only the api container migrates, so the others don't race it.
if [ "${RUN_MIGRATIONS:-false}" = "true" ]; then
  php artisan migrate --force
  php artisan scout:sync-index-settings || echo "warning: search index settings not synced (is Meilisearch up?)"
fi

exec "$@"
