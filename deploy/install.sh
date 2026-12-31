#!/bin/sh
# 进恩哥版 UDX710 管理后台安装脚本
# 仅替换 /home/root/6677 下的 server、dist 和 WiFi 脚本，不刷内核、不刷 rootfs。

APP=/home/root/6677
PKG_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TS=$(date +%Y%m%d-%H%M%S)
BAK="$APP/backup-jinen-$TS"
LOG=/tmp/jinen-install.log

exec >"$LOG" 2>&1

echo "=== 进恩哥版后台安装开始: $(date) ==="
echo "PKG_DIR=$PKG_DIR"
echo "APP=$APP"

if [ ! -f "$PKG_DIR/server" ] || [ ! -d "$PKG_DIR/dist" ] || [ ! -f "$PKG_DIR/jinen_wifi.sh" ]; then
    echo "ERROR=安装包不完整，缺少 server/dist/jinen_wifi.sh"
    exit 1
fi

mkdir -p "$BAK"
mkdir -p "$APP/dist"

if [ -f "$APP/server" ]; then
    cp -a "$APP/server" "$BAK/server"
    echo "已备份旧 server -> $BAK/server"
fi
if [ -d "$APP/dist" ]; then
    cp -a "$APP/dist" "$BAK/dist"
    echo "已备份旧 dist -> $BAK/dist"
fi
[ -f "$APP/jinen_wifi.sh" ] && cp -a "$APP/jinen_wifi.sh" "$BAK/jinen_wifi.sh"

cp -f "$PKG_DIR/server" "$APP/server.new"
cp -f "$PKG_DIR/jinen_wifi.sh" "$APP/jinen_wifi.sh"
rm -rf "$APP/dist.new"
cp -a "$PKG_DIR/dist" "$APP/dist.new"
chmod 755 "$APP/server.new" "$APP/jinen_wifi.sh"

OLD_PID=$(pidof server 2>/dev/null)
if [ -n "$OLD_PID" ]; then
    echo "停止旧后台 PID: $OLD_PID"
    kill $OLD_PID 2>/dev/null
    i=0
    while [ "$i" -lt 8 ]; do
        if ! pidof server >/dev/null 2>&1; then break; fi
        sleep 1
        i=$((i + 1))
    done
    pidof server 2>/dev/null | while read -r p; do kill -9 "$p" 2>/dev/null; done
fi

mv -f "$APP/server.new" "$APP/server"
rm -rf "$APP/dist.old"
[ -d "$APP/dist" ] && mv "$APP/dist" "$APP/dist.old"
mv "$APP/dist.new" "$APP/dist"
chmod -R 755 "$APP/dist"

cd "$APP" || exit 1
setsid ./server >/tmp/6677.log 2>&1 </dev/null &
NEW_PID=$!
echo "新后台已启动 PID=$NEW_PID"

ok=0
i=0
while [ "$i" -lt 15 ]; do
    sleep 1
    code=$(curl -s -m 2 -o /tmp/jinen-auth.status -w '%{http_code}' http://127.0.0.1:6677/api/auth/status 2>/dev/null || echo 000)
    echo "等待后台响应... $i/15 HTTP=$code"
    if [ "$code" != "000" ] && [ -n "$code" ]; then
        ok=1
        break
    fi
    if ! kill -0 "$NEW_PID" 2>/dev/null; then
        echo "新进程已退出，尝试等待其他 server 进程"
    fi
    i=$((i + 1))
done

if [ "$ok" != "1" ]; then
    echo "ERROR=新后台未正常响应，开始回滚"
    pidof server 2>/dev/null | while read -r p; do kill -9 "$p" 2>/dev/null; done
    sleep 1
    if [ -f "$BAK/server" ]; then
        cp -a "$BAK/server" "$APP/server"
    fi
    if [ -d "$BAK/dist" ]; then
        rm -rf "$APP/dist"
        cp -a "$BAK/dist" "$APP/dist"
    else
        rm -rf "$APP/dist"
    fi
    cd "$APP" || exit 1
    setsid ./server >/tmp/6677.log 2>&1 </dev/null &
    sleep 4
    echo "ROLLBACK_DONE"
    echo "=== 安装失败，已回滚 ==="
    exit 2
fi

rm -rf "$APP/dist.old"
echo "INSTALL_OK"
echo "后台地址: http://192.168.1.1/"
echo "WiFi 脚本: $APP/jinen_wifi.sh"
echo "备份目录: $BAK"
echo "=== 安装完成: $(date) ==="
