#!/bin/bash
set -euo pipefail

APP_DIR=/var/www/html
DATA_DIR=/data
SETTINGS_FILE="$APP_DIR/settings.local.php"
DB_FILE="${DB_CONNECTION:-clicks.db}"

mkdir -p "$DATA_DIR"/{db,logs,ycclogs,tmp,backups} \
         "$DATA_DIR"/caching/{landings,whites,whites_curl,devices,currency,proxyvpn,runtime}

# code/{logs,ycclogs,tmp,backups,caching} ship empty (.gitkeep only in the
# real project), so the whole directory can move to the volume. code/db and
# code/bases carry real PHP/data files (db.php, db.sql, default.json,
# common.json, bots.txt, geoip2.phar, the DeviceDetector regex tree) that
# must stay in the image — those two are handled separately below.
for d in logs ycclogs tmp backups caching; do
    if [ ! -L "$APP_DIR/$d" ]; then
        rm -rf "${APP_DIR:?}/$d"
        ln -s "$DATA_DIR/$d" "$APP_DIR/$d"
    fi
done

# Only the sqlite file (+ its WAL/SHM siblings) is runtime state inside db/;
# db.php/db.sql/default.json/common.json stay as shipped in the image.
for suffix in "" -wal -shm; do
    link="$APP_DIR/db/${DB_FILE}${suffix}"
    if [ -e "$link" ] && [ ! -L "$link" ]; then
        rm -f "$link"
    fi
    [ -L "$link" ] || ln -s "$DATA_DIR/db/${DB_FILE}${suffix}" "$link"
done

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
    'dbConnection'  => '${DB_FILE}',
    'debug'         => ${DEBUG_VALUE},
    'timezone'      => '${TIMEZONE:-UTC}',
];
PHP
fi

# Permissions fixed before anything network-dependent runs, so a flaky
# download below never leaves /data in a half-owned state the app can't use.
chown -R www-data:www-data "$DATA_DIR" "$APP_DIR/db" "$APP_DIR/bases" "$SETTINGS_FILE"
chmod 0640 "$SETTINGS_FILE"
find "$DATA_DIR" -type d -exec chmod 0775 {} +
find "$DATA_DIR" -type f -exec chmod 0664 {} +

# GeoLite2 country + ASN databases, same source install.sh pulls from.
# Not persisted on the volume: a few hundred KB, cheap to refetch on every
# boot, and this keeps the shipped bots.txt/geoip2.phar/device-detector tree
# under bases/ untouched instead of being replaced by an empty mount.
# Best-effort: a GitHub hiccup here degrades GEO/ASN filtering, it must not
# take the whole app down (set -e would otherwise abort the entrypoint here,
# before php-fpm/nginx ever start).
if ! curl -fsSL https://github.com/sapics/ip-location-db/releases/download/latest/geolite2-country.mmdb \
    -o "$APP_DIR/bases/country.mmdb"; then
    echo "warning: failed to download country.mmdb, GEO filters will not match until this succeeds" >&2
fi
if ! curl -fsSL https://github.com/sapics/ip-location-db/releases/download/latest/origin-asn.mmdb \
    -o "$APP_DIR/bases/asn.mmdb"; then
    echo "warning: failed to download asn.mmdb, ASN filters will not match until this succeeds" >&2
fi
chown www-data:www-data "$APP_DIR"/bases/*.mmdb 2>/dev/null || true

exec supervisord -c /etc/supervisor/conf.d/supervisord.conf
