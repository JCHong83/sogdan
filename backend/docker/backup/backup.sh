#!/bin/sh
# Loops forever: dump, upload, optional heartbeat ping, sleep.
# Old dumps are deleted by the bucket's lifecycle rule (docs/deployment.md).
set -u
: "${BACKUP_BUCKET:?}" "${BACKUP_ENDPOINT:?}" "${AWS_ACCESS_KEY_ID:?}" "${AWS_SECRET_ACCESS_KEY:?}"
: "${PGHOST:=postgres}" "${PGUSER:?}" "${PGPASSWORD:?}" "${PGDATABASE:?}"
export PGHOST
interval="${BACKUP_INTERVAL_SECONDS:-3600}"

# R2 rejects the extra checksums newer AWS CLIs send by default.
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-auto}"
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required

until pg_isready -q; do sleep 5; done

while true; do
  name="$PGDATABASE-$(date -u +%Y%m%dT%H%M%SZ).dump"
  file="/tmp/$name"
  if pg_dump --format=custom --file="$file" \
     && aws s3 cp --only-show-errors "$file" "s3://$BACKUP_BUCKET/postgres/$name" --endpoint-url "$BACKUP_ENDPOINT"; then
    echo "backup ok: $name ($(du -h "$file" | cut -f1))"
    # Optional: a dead man's switch (e.g. healthchecks.io) alerts when pings stop.
    [ -n "${BACKUP_PING_URL:-}" ] && wget -q -O /dev/null "$BACKUP_PING_URL" || true
  else
    echo "backup FAILED: $name" >&2
    [ -n "${BACKUP_PING_URL:-}" ] && wget -q -O /dev/null "$BACKUP_PING_URL/fail" || true
  fi
  rm -f "$file"
  sleep "$interval"
done
