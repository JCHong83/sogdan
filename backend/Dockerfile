# Production image for the Laravel API: web (FrankenPHP), queue worker,
# scheduler and Reverb all run from it with different commands
# (see compose.production.yaml). The development image is docker/Dockerfile.

# ---- PHP dependencies ---------------------------------------------------------
FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-autoloader --no-interaction --prefer-dist --ignore-platform-reqs

# ---- runtime -------------------------------------------------------------------
FROM dunglas/frankenphp:1-php8.4-bookworm

RUN install-php-extensions pdo_pgsql pgsql intl bcmath pcntl zip gd exif opcache

COPY docker/production/php.ini "$PHP_INI_DIR/conf.d/zz-production.ini"
COPY docker/production/Caddyfile /etc/frankenphp/Caddyfile
COPY docker/production/entrypoint.sh /usr/local/bin/entrypoint
COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer

WORKDIR /app
COPY --from=vendor /app/vendor ./vendor
COPY . .

# Autoloader, package discovery and the admin panel's assets (not in git).
# APP_KEY here is a throwaway: config isn't cached at build time.
RUN APP_KEY=base64:$(head -c 32 /dev/urandom | base64) \
    composer dump-autoload --optimize --classmap-authoritative --no-dev \
    && APP_KEY=base64:$(head -c 32 /dev/urandom | base64) php artisan filament:optimize \
    && rm -f bootstrap/cache/config.php \
    && rm /usr/local/bin/composer \
    && chown -R www-data:www-data storage bootstrap/cache /data/caddy /config/caddy

USER www-data
ENV SERVER_NAME=:8000
EXPOSE 8000

ENTRYPOINT ["entrypoint"]
CMD ["frankenphp", "run", "--config", "/etc/frankenphp/Caddyfile"]
