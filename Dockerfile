FROM php:8.4-fpm-bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
        nginx supervisor curl unzip ca-certificates \
        libzip-dev libcurl4-openssl-dev libmaxminddb-dev libmaxminddb0 \
    && docker-php-ext-install pdo_sqlite sqlite3 mbstring zip curl \
    && printf "\n" | pecl install apcu \
    && printf "\n" | pecl install maxminddb \
    && docker-php-ext-enable apcu maxminddb \
    && apt-get purge -y --auto-remove libzip-dev libcurl4-openssl-dev libmaxminddb-dev \
    && rm -rf /var/lib/apt/lists/* /tmp/pear

WORKDIR /var/www/html

# code/ is the only directory the upstream README says is needed for deployment.
RUN curl -fsSL https://github.com/dvygolov/YellowTDS/archive/refs/heads/multipleconfigs.zip -o /tmp/yellowtds.zip \
    && unzip -q /tmp/yellowtds.zip -d /tmp \
    && cp -r /tmp/YellowTDS-multipleconfigs/code/. /var/www/html/ \
    && rm -rf /tmp/yellowtds.zip /tmp/YellowTDS-multipleconfigs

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
