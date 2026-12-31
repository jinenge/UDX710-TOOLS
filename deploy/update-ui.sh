#!/bin/sh
set -eu
APP_DIR=/home/root/6677
TS=$(date +%Y%m%d-%H%M%S)
BACKUP="$APP_DIR/backup-ui-$TS"
mkdir -p "$BACKUP"
[ -f "$APP_DIR/dist/index.html" ] && cp -a "$APP_DIR/dist/index.html" "$BACKUP/index.html"
[ -f "$APP_DIR/jinen_wifi.sh" ] && cp -a "$APP_DIR/jinen_wifi.sh" "$BACKUP/jinen_wifi.sh"
cp -a "$(dirname "$0")/dist/." "$APP_DIR/dist/"
cp -a "$(dirname "$0")/jinen_wifi.sh" "$APP_DIR/jinen_wifi.sh"
chmod +x "$APP_DIR/jinen_wifi.sh"
sh -n "$APP_DIR/jinen_wifi.sh"
echo "UPDATE_OK"
echo "BACKUP=$BACKUP"
