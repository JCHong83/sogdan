# Database backups: pg_dump of the production database, uploaded to an
# S3-compatible bucket (Cloudflare R2) every BACKUP_INTERVAL_SECONDS.
FROM postgres:17-alpine
RUN apk add --no-cache aws-cli
COPY backup.sh /usr/local/bin/backup
USER postgres
CMD ["backup"]
