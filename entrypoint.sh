#!/bin/bash
set -euo pipefail

APP_DIR=/var/www/html
DATA_DIR=/data
SETTINGS_FILE="$APP_DIR/settings.local.php"

mkdir -p "$DATA_DIR"/{db,logs,ycclogs,tmp,backups,bases} \
         "$DATA_DIR"/caching/{landings,whites,whites_curl,devices,currency,proxyvpn,runtime}

# Persist the mutable directories on the mounted volume; code/ itself stays
# in the image so a redeploy doesn't need to re-pull the repo.
for d in db logs ycclogs tmp backups bases caching; do
    if [ ! -L "$APP_DIR/$d" ]; then
        rm -rf "$APP_DIR/$d"
        ln -s "$DATA_DIR/$d" "$APP_DIR/$d"
    fi
done

# GeoLite2 country + ASN databases, same source install.sh pulls from.
if [ ! -f "$DATA_DIR/bases/country.mmdb" ]; then
    curl -fsSL https://github.com/sapics/ip-location-db/releases/download/latest/geolite2-country.mmdb \
        -o "$DATA_DIR/bases/country.mmdb"
fi
if [ ! -f "$DATA_DIR/bases/asn.mmdb" ]; then
    curl -fsSL https://github.com/sapics/ip-location-db/releases/download/latest/origin-asn.mmdb \
        -o "$DATA_DIR/bases/asn.mmdb"
fi

DEBUG_VALUE="false"
if [ "${DEBUG:-false}" = "true" ]; then
    DEBUG_VALUE="true"
fi

# Written once; the admin panel's Settings button rewrites this file on its
# own afterwards, so this block never overwrites an existing config.
if [ ! -f "$SETTINGS_FILE" ]; then
    if [ -z "${ADMIN_PASSWORD:-}" ]; then
        echo "ADMIN_PASSWORD is not set. Refusing to boot with the upstream default password." >&2
        exit 1
    fi
    cat > "$SETTINGS_FILE" <<PHP
<?php
return [
    'adminPassword' => '${ADMIN_PASSWORD}',
    'adminDomain'   => '${ADMIN_DOMAIN:-}',
    'adminIp'       => '${ADMIN_IP:-}',
    'adminPath'     => '${ADMIN_PATH:-admin}',
    'apiKey'        => '${API_KEY:-}',
    'dbConnection'  => '${DB_CONNECTION:-clicks.db}',
    'debug'         => ${DEBUG_VALUE},
    'timezone'      => '${TIMEZONE:-UTC}',
];
PHP
fi

chown -R www-data:www-data "$DATA_DIR" "$SETTINGS_FILE"
chmod 0640 "$SETTINGS_FILE"
find "$DATA_DIR" -type d -exec chmod 0775 {} +
find "$DATA_DIR" -type f -exec chmod 0664 {} +

exec supervisord -c /etc/supervisor/conf.d/supervisord.conf
