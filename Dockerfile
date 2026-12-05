FROM php:8.4-fpm-bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
        nginx supervisor curl ca-certificates \
        libonig-dev libzip-dev libcurl4-openssl-dev libmaxminddb-dev libmaxminddb0 \
    && docker-php-ext-install mbstring zip curl \
    && printf "\n" | pecl install apcu \
    && printf "\n" | pecl install maxminddb \
    && docker-php-ext-enable apcu maxminddb \
    && rm -rf /var/lib/apt/lists/* /tmp/pear \
    # pdo_sqlite/sqlite3 ship already compiled into this base image (confirmed
    # by "already loaded" during docker-php-ext-install); rebuilding them as
    # shared modules collides with that build, so this just verifies they're
    # really there instead of silently trusting it.
    && php -r 'exit((extension_loaded("pdo_sqlite") && extension_loaded("sqlite3")) ? 0 : 1);'

WORKDIR /var/www/html

# Vendored copy of the upstream code/ directory (branch multipleconfigs) —
# the only directory the project's own README says is needed for deployment.
COPY YellowTDS-multipleconfigs/code/ /var/www/html/

COPY nginx-site.conf /etc/nginx/sites-available/default
COPY supervisord.conf /etc/supervisor/conf.d/supervisord.conf
COPY entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh \
    && rm -f /etc/nginx/sites-enabled/default \
    && ln -s /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default \
    && sed -i 's/^listen = .*/listen = 127.0.0.1:9000/' /usr/local/etc/php-fpm.d/www.conf \
    && chown -R www-data:www-data /var/www/html

EXPOSE 80
ENTRYPOINT ["/entrypoint.sh"]
