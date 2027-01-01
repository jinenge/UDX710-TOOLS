#!/bin/sh
# 进恩哥 WiFi 管理脚本（UDX710 / aic8800 双频）
# 适配：wlan1=2.4G，wlan0=5G；配置位于 /var/mm

MM_DIR=/var/mm
RUN_DIR=/var/run/hostapd
LOG_DIR=/tmp
APP_DIR=/home/root/6677

DEFAULT_WIFI_SSID="jinenge.us.kg"
DEFAULT_WIFI_PASSWORD="password"
DEFAULT_2G_CHANNEL="0"
DEFAULT_5G_CHANNEL="0"
DEFAULT_WIFI_MODE="n40"
DEFAULT_5G_WIFI_MODE="ax80"

norm_band() {
    case "$1" in
        2.4|2.4G|2g|2G) echo 2g ;;
        5|5G|5g) echo 5g ;;
        *) echo "" ;;
    esac
}

band_vars() {
    BAND="$1"
    if [ "$BAND" = "2g" ]; then
        IFACE=wlan1
        CONF="$MM_DIR/hostapd_2.4g.conf"
        INI="$MM_DIR/hotspot_config.ini.HOSTAPD"
        SECTION=HOSTAPD
        BIN=/usr/sbin/hostapd
        BIN_NAME=hostapd
        LABEL=2.4G
    else
        BAND=5g
        IFACE=wlan0
        CONF="$MM_DIR/hostapd_5g.conf"
        INI="$MM_DIR/hotspot_config.ini.HOSTAPD-5G"
        SECTION=HOSTAPD-5G
        BIN=/usr/sbin/hostapd_5g
        BIN_NAME=hostapd_5g
        LABEL=5G
    fi
    LOG_FILE="$LOG_DIR/jinen_hostapd_${BAND}.log"
    PID_FILE="$LOG_DIR/jinen_hostapd_${BAND}.pid"
}

ini_get() {
    file="$1"; section="$2"; key="$3"
    S="$section" K="$key" awk '
        /^\[/ { insec = ($0 == "[" ENVIRON["S"] "]") }
        insec && index($0, ENVIRON["K"] "=") == 1 {
            line = $0
            sub("^" ENVIRON["K"] "=", "", line)
            print line
            exit
        }
    ' "$file" 2>/dev/null
}

ini_set() {
    file="$1"; section="$2"; key="$3"; value="$4"
    S="$section" K="$key" V="$value" awk '
        BEGIN { insec = 0; done = 0; sec = "[" ENVIRON["S"] "]" }
        /^\[/ {
            if (insec && !done) {
                print ENVIRON["K"] "=" ENVIRON["V"]
                done = 1
            }
            insec = ($0 == sec)
            print
            next
        }
        insec && index($0, ENVIRON["K"] "=") == 1 {
            print ENVIRON["K"] "=" ENVIRON["V"]
            done = 1
            next
        }
        { print }
        END {
            if (!done) {
                if (!insec) print sec
                print ENVIRON["K"] "=" ENVIRON["V"]
            }
        }
    ' "$file" > "$file.jinen-tmp" 2>/dev/null && mv "$file.jinen-tmp" "$file"
}

conf_get() {
    file="$1"; key="$2"
    K="$key" awk -F= '
        $1 == ENVIRON["K"] {
            sub("^[^=]*=", "", $0)
            print $0
            exit
        }
    ' "$file" 2>/dev/null
}

conf_set() {
    file="$1"; key="$2"; value="$3"
    K="$key" V="$value" awk '
        BEGIN { done = 0 }
        index($0, ENVIRON["K"] "=") == 1 {
            print ENVIRON["K"] "=" ENVIRON["V"]
            done = 1
            next
        }
        { print }
        END { if (!done) print ENVIRON["K"] "=" ENVIRON["V"] }
    ' "$file" > "$file.jinen-tmp" 2>/dev/null && mv "$file.jinen-tmp" "$file"
}

conf_set_if_exists() {
    file="$1"; key="$2"; value="$3"
    K="$key" V="$value" awk '
        BEGIN { done = 0 }
        index($0, ENVIRON["K"] "=") == 1 {
            print ENVIRON["K"] "=" ENVIRON["V"]
            done = 1
            next
        }
        { print }
        END { if (!done) exit 0 }
    ' "$file" > "$file.jinen-tmp" 2>/dev/null && mv "$file.jinen-tmp" "$file"
}

conf_delete() {
    file="$1"; key="$2"
    K="$key" awk '
        index($0, ENVIRON["K"] "=") != 1 { print }
    ' "$file" > "$file.jinen-tmp" 2>/dev/null && mv "$file.jinen-tmp" "$file"
}

valid_channel() {
    band="$1"; ch="$2"
    if [ "$band" = "2g" ]; then
        case "$ch" in
            0|1|2|3|4|5|6|7|8|9|10|11|12|13) return 0 ;;
            *) return 1 ;;
        esac
    fi
    case "$ch" in
        0|36|40|44|48|149|153|157|161) return 0 ;;
        *) return 1 ;;
    esac
}

stop_band() {
    band_vars "$1"
    if [ -f "$PID_FILE" ]; then
        oldpid=$(cat "$PID_FILE" 2>/dev/null)
        [ -n "$oldpid" ] && kill "$oldpid" 2>/dev/null
        rm -f "$PID_FILE"
    fi
    pidof "$BIN_NAME" 2>/dev/null | while read -r p; do
        kill "$p" 2>/dev/null
    done
    sleep 1
    pidof "$BIN_NAME" 2>/dev/null | while read -r p; do
        kill -9 "$p" 2>/dev/null
    done
    sleep 1
}

start_band() {
    band_vars "$1"
    if [ ! -x "$BIN" ]; then
        echo "ERROR=缺少 hostapd 程序: $BIN"
        return 1
    fi
    if [ ! -f "$CONF" ]; then
        echo "ERROR=缺少配置文件: $CONF"
        return 1
    fi

    stop_band "$BAND" >/dev/null 2>&1

    setsid "$BIN" "$CONF" >"$LOG_FILE" 2>&1 < /dev/null &
    echo $! > "$PID_FILE"

    i=0
    while [ "$i" -lt 12 ]; do
        sleep 1
        state=$(hostapd_cli -i "$IFACE" status 2>/dev/null | awk -F= '/^state=/{print $2; exit}')
        if [ "$state" = "ENABLED" ]; then
            return 0
        fi
        i=$((i + 1))
    done

    echo "ERROR=启动后未进入 ENABLED"
    if [ -f "$LOG_FILE" ]; then
        echo "LOG_BEGIN"
        tail -n 30 "$LOG_FILE" 2>/dev/null
        echo "LOG_END"
    fi
    return 1
}

apply_mode() {
    band="$1"; mode="$2"
    band_vars "$band"

    conf_set "$CONF" ieee80211n 1
    conf_set "$CONF" wpa 2
    conf_set "$CONF" wpa_key_mgmt WPA-PSK
    conf_set "$CONF" rsn_pairwise CCMP
    conf_set "$CONF" wmm_enabled 1
    conf_delete "$CONF" secondary_channel

    if [ "$band" = "2g" ]; then
        conf_set "$CONF" hw_mode g
        conf_set "$CONF" country_code CN
        conf_set "$CONF" chanlist 1-13
        conf_set "$CONF" ht_capab '[SHORT-GI-20][SHORT-GI-40][HT40+]'
        if [ "$mode" = "ax40" ]; then
            conf_set "$CONF" ieee80211ac 1
            conf_set "$CONF" ieee80211ax 1
            conf_set "$CONF" vht_oper_chwidth 0
            conf_set "$CONF" he_oper_chwidth 0
            conf_set "$CONF" vht_capab '[SHORT-GI-40][VHT40+][MAX-A-MPDU-LEN-EXP7]'
        elif [ "$mode" = "ac40" ] || [ "$mode" = "ac80" ]; then
            conf_set "$CONF" ieee80211ac 1
            conf_set "$CONF" ieee80211ax 0
            conf_set "$CONF" vht_oper_chwidth 0
            conf_set "$CONF" he_oper_chwidth 0
            conf_set "$CONF" vht_capab '[SHORT-GI-40][VHT40+][MAX-A-MPDU-LEN-EXP7]'
        else
            conf_set "$CONF" ieee80211ac 0
            conf_set "$CONF" ieee80211ax 0
            conf_set_if_exists "$CONF" vht_oper_chwidth 0
            conf_set_if_exists "$CONF" he_oper_chwidth 0
        fi
        return 0
    fi

    conf_set "$CONF" hw_mode a
    conf_set "$CONF" country_code CN
    conf_set "$CONF" ht_capab '[SHORT-GI-20][SHORT-GI-40][HT40+]'

    case "$mode" in
        ac40)
            conf_set "$CONF" ieee80211ac 1
            conf_set "$CONF" ieee80211ax 0
            conf_set "$CONF" vht_oper_chwidth 0
            conf_set "$CONF" he_oper_chwidth 0
            conf_set "$CONF" vht_capab '[SHORT-GI-40][VHT40+][MAX-A-MPDU-LEN-EXP7]'
            ;;
        ac80)
            conf_set "$CONF" ieee80211ac 1
            conf_set "$CONF" ieee80211ax 0
            conf_set "$CONF" vht_oper_chwidth 1
            conf_set "$CONF" he_oper_chwidth 0
            conf_set "$CONF" vht_capab '[SHORT-GI-40][VHT40+][SHORT-GI-80][MAX-A-MPDU-LEN-EXP7]'
            ;;
        ax80)
            conf_set "$CONF" ieee80211ac 1
            conf_set "$CONF" ieee80211ax 1
            conf_set "$CONF" vht_oper_chwidth 1
            conf_set "$CONF" he_oper_chwidth 1
            conf_set "$CONF" vht_capab '[SHORT-GI-40][VHT40+][SHORT-GI-80][MAX-A-MPDU-LEN-EXP7]'
            conf_set "$CONF" he_basic_mcs_nss_set 65530
            conf_set "$CONF" he_twt_required 0
            conf_set "$CONF" he_su_beamformee 1
            ;;
        n40|*)
            conf_set "$CONF" ieee80211ac 0
            conf_set "$CONF" ieee80211ax 0
            conf_set_if_exists "$CONF" vht_oper_chwidth 0
            conf_set_if_exists "$CONF" he_oper_chwidth 0
            ;;
    esac
}

emit_status() {
    for b in 2g 5g; do
        band_vars "$b"
        echo "band_${b}_label=$LABEL"
        echo "band_${b}_iface=$IFACE"
        echo "band_${b}_enabled=$(ini_get "$INI" "$SECTION" enable)"
        echo "band_${b}_ssid=$(ini_get "$INI" "$SECTION" ssid)"
        current_password=$(ini_get "$INI" "$SECTION" password)
        if [ -z "$current_password" ]; then
            current_password=$(conf_get "$CONF" wpa_passphrase)
        fi
        echo "band_${b}_password=$current_password"
        echo "band_${b}_channel_cfg=$(conf_get "$CONF" channel)"
        echo "band_${b}_mode_ac=$(conf_get "$CONF" ieee80211ac)"
        echo "band_${b}_mode_ax=$(conf_get "$CONF" ieee80211ax)"
        echo "band_${b}_vht_width=$(conf_get "$CONF" vht_oper_chwidth)"
        echo "band_${b}_he_width=$(conf_get "$CONF" he_oper_chwidth)"

        cli=$(hostapd_cli -i "$IFACE" status 2>/dev/null)
        if [ -z "$cli" ]; then
            echo "live_${b}_state=STOPPED"
        else
            echo "$cli" | awk -v p="live_${b}_" '{print p $0}'
        fi
    done
    if [ -r /sys/module/aic8800D80_fdrv/parameters/nss ]; then
        echo "nss_5g=$(cat /sys/module/aic8800D80_fdrv/parameters/nss 2>/dev/null)"
    else
        echo "nss_5g=unknown"
    fi
}

CLIENT_DB="$APP_DIR/jinen_wifi_clients.conf"
DHCP_LEASE_FILES="/tmp/dhcp.leases /var/lib/dhcp/dhcpd.leases /var/lib/misc/dnsmasq.leases /etc/dnsmasq.leases /mnt/data/dhcp.leases /var/run/dnsmasq/dhcp.leases"

mac_lower() {
    echo "$1" | tr 'A-F' 'a-f'
}

lookup_hostname() {
    m=$(mac_lower "$1")
    for f in $DHCP_LEASE_FILES; do
        [ -r "$f" ] || continue
        h=$(awk -v m="$m" '
            tolower($2) == m { print $4; exit }
            tolower($1) == m { print $3; exit }
        ' "$f" 2>/dev/null)
        if [ -n "$h" ] && [ "$h" != "*" ] && [ "$h" != "?" ]; then
            echo "$h" | tr '|' ' ' | tr '\r\n' '  '
            return 0
        fi
    done
    echo ""
}

lookup_remark() {
    m=$(mac_lower "$1")
    [ -r "$CLIENT_DB" ] || { echo ""; return 0; }
    awk -F'=' -v m="$m" '
        $1 == m {
            line=$0
            sub(/^[^=]*=/, "", line)
            print line
            exit
        }
    ' "$CLIENT_DB" 2>/dev/null | tr '|' ' ' | tr '\r\n' '  '
}

lookup_ip() {
    m=$(mac_lower "$1")
    awk -v m="$m" '
        $4 == m && $1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ { print $1; exit }
    ' /proc/net/arp 2>/dev/null
}

emit_clients() {
    for b in 2g 5g; do
        band_vars "$b"
        f1="/tmp/jinen_sta_${b}_1.txt"
        f2="/tmp/jinen_sta_${b}_2.txt"
        info="/tmp/jinen_client_info_${b}.txt"

        hostapd_cli -i "$IFACE" all_sta 2>/dev/null > "$f1"
        sleep 1
        hostapd_cli -i "$IFACE" all_sta 2>/dev/null > "$f2"

        : > "$info"
        awk '/^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/ { print tolower($0) }' "$f2" 2>/dev/null | while read -r m; do
            [ -n "$m" ] || continue
            h=$(lookup_hostname "$m")
            r=$(lookup_remark "$m")
            ip=$(lookup_ip "$m")
            printf '%s|%s|%s|%s\n' "$m" "$h" "$r" "$ip" >> "$info"
        done

        awk -v b="$b" -v f1="$f1" -v f2="$f2" -v info="$info" '
            function reset_first() {
                fmac=""; frx="0"; ftx="0"
            }
            function reset_second() {
                mac=""; signal=""; rx=""; tx=""; ctime=""; rbytes="0"; tbytes="0"
            }
            function flush_second() {
                if (mac != "") {
                    host = info_host[mac]
                    remark = info_remark[mac]
                    ip = info_ip[mac]
                    drx = rbytes - frx[mac]
                    dtx = tbytes - ftx[mac]
                    if (drx < 0) drx = 0
                    if (dtx < 0) dtx = 0
                    rxspd = sprintf("%.2f", drx * 8 / 1000000)
                    txspd = sprintf("%.2f", dtx * 8 / 1000000)
                    print "client=" b "|" mac "|" signal "|" rx "|" tx "|" ctime "|" rbytes "|" tbytes "|" host "|" remark "|" rxspd "|" txspd "|" ip
                }
                reset_second()
            }
            FNR == NR {
                if (index($0, "|") > 0) {
                    split($0, a, "|")
                    info_host[a[1]] = a[2]
                    info_remark[a[1]] = a[3]
                    info_ip[a[1]] = a[4]
                }
                next
            }
            FILENAME == f1 {
                if ($0 ~ /^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/) {
                    fmac = tolower($0)
                    next
                }
                if ($0 ~ /^rx_bytes=/) {
                    v=$0; sub(/^rx_bytes=/, "", v); frx[fmac]=v
                }
                if ($0 ~ /^tx_bytes=/) {
                    v=$0; sub(/^tx_bytes=/, "", v); ftx[fmac]=v
                }
                next
            }
            FILENAME == f2 {
                if ($0 ~ /^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/) {
                    flush_second()
                    mac=tolower($0)
                    next
                }
                if ($0 ~ /^signal=/) { signal=$0; sub(/^signal=/, "", signal); next }
                if ($0 ~ /^rx_rate_info=/) { rx=$0; sub(/^rx_rate_info=/, "", rx); next }
                if ($0 ~ /^tx_rate_info=/) { tx=$0; sub(/^tx_rate_info=/, "", tx); next }
                if ($0 ~ /^connected_time=/) { ctime=$0; sub(/^connected_time=/, "", ctime); next }
                if ($0 ~ /^rx_bytes=/) { rbytes=$0; sub(/^rx_bytes=/, "", rbytes); next }
                if ($0 ~ /^tx_bytes=/) { tbytes=$0; sub(/^tx_bytes=/, "", tbytes); next }
                if ($0 == "") flush_second()
            }
            END { flush_second() }
        ' "$info" "$f1" "$f2" 2>/dev/null
    done
}

do_remark() {
    mac=$(mac_lower "$1")
    name=$(printf '%s' "$2" | tr -d '\r\n|' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    case "$mac" in
        *[!0-9a-f:]*)
            echo "RESULT=FAIL"
            echo "ERROR=MAC 地址格式错误"
            return 1
            ;;
    esac
    if [ "${#mac}" -ne 17 ]; then
        echo "RESULT=FAIL"
        echo "ERROR=MAC 地址格式错误"
        return 1
    fi

    mkdir -p "$APP_DIR" 2>/dev/null
    tmp="$CLIENT_DB.jinen-tmp"
    if [ -z "$name" ]; then
        awk -F'=' -v m="$mac" '
            $1 != m { print }
        ' "$CLIENT_DB" > "$tmp" 2>/dev/null || : > "$tmp"
    else
        M="$mac" N="$name" awk -F'=' '
            BEGIN { done = 0 }
            {
                key = $1
                if (key == ENVIRON["M"]) {
                    print ENVIRON["M"] "=" ENVIRON["N"]
                    done = 1
                    next
                }
                print
            }
            END {
                if (!done) print ENVIRON["M"] "=" ENVIRON["N"]
            }
        ' "$CLIENT_DB" > "$tmp" 2>/dev/null || printf '%s=%s\n' "$mac" "$name" > "$tmp"
    fi
    mv "$tmp" "$CLIENT_DB" 2>/dev/null
    echo "RESULT=OK"
    echo "MAC=$mac"
    echo "REMARK=$name"
}

do_save() {
    raw_band="$1"; ssid="$2"; password="$3"; channel="$4"; mode="$5"
    b=$(norm_band "$raw_band")
    if [ -z "$b" ]; then
        echo "RESULT=FAIL"
        echo "ERROR=频段错误"
        return 1
    fi
    band_vars "$b"

    if [ -z "$ssid" ]; then
        echo "RESULT=FAIL"
        echo "ERROR=WiFi名称不能为空"
        return 1
    fi
    if [ "${#ssid}" -gt 32 ]; then
        echo "RESULT=FAIL"
        echo "ERROR=WiFi名称不能超过32个字符"
        return 1
    fi
    if [ -n "$password" ] && { [ "${#password}" -lt 8 ] || [ "${#password}" -gt 63 ]; }; then
        echo "RESULT=FAIL"
        echo "ERROR=WiFi密码必须为8到63位；留空表示不修改"
        return 1
    fi
    if ! valid_channel "$b" "$channel"; then
        echo "RESULT=FAIL"
        echo "ERROR=信道不合法"
        return 1
    fi
    case "$mode" in
        n40|ac40|ac80|ax40|ax80) ;;
        *) mode=n40 ;;
    esac

    ts=$(date +%Y%m%d-%H%M%S)
    conf_bak="$CONF.bak-jinen-$ts"
    ini_bak="$INI.bak-jinen-$ts"
    cp "$CONF" "$conf_bak" 2>/dev/null
    cp "$INI" "$ini_bak" 2>/dev/null

    ini_set "$INI" "$SECTION" ssid "$ssid"
    ini_set "$INI" "$SECTION" enable 1
    if [ -n "$password" ]; then
        ini_set "$INI" "$SECTION" password "$password"
    fi

    conf_set "$CONF" ssid "$ssid"
    conf_set "$CONF" channel "$channel"
    if [ -n "$password" ]; then
        conf_set "$CONF" wpa_passphrase "$password"
    fi
    apply_mode "$b" "$mode"

    if start_band "$b"; then
        echo "RESULT=OK"
        echo "BAND=$b"
        echo "SSID=$ssid"
        echo "CHANNEL=$channel"
        echo "MODE=$mode"
        echo "BACKUP_CONF=$conf_bak"
        echo "BACKUP_INI=$ini_bak"
        return 0
    fi

    echo "RESULT=FAIL"
    echo "ERROR=热点启动失败，已自动恢复原配置"
    if [ -f "$conf_bak" ]; then cp "$conf_bak" "$CONF"; fi
    if [ -f "$ini_bak" ]; then cp "$ini_bak" "$INI"; fi
    start_band "$b" >/dev/null 2>&1
    return 1
}

do_enable() {
    b=$(norm_band "$1")
    [ -z "$b" ] && { echo "RESULT=FAIL"; echo "ERROR=频段错误"; return 1; }
    band_vars "$b"
    ini_set "$INI" "$SECTION" enable 1
    if start_band "$b"; then
        echo "RESULT=OK"
        echo "BAND=$b"
    else
        echo "RESULT=FAIL"
        echo "ERROR=开启失败，请查看日志"
        return 1
    fi
}

do_disable() {
    b=$(norm_band "$1")
    [ -z "$b" ] && { echo "RESULT=FAIL"; echo "ERROR=频段错误"; return 1; }
    band_vars "$b"
    ini_set "$INI" "$SECTION" enable 0
    stop_band "$b"
    echo "RESULT=OK"
    echo "BAND=$b"
}

do_restart() {
    b=$(norm_band "$1")
    [ -z "$b" ] && { echo "RESULT=FAIL"; echo "ERROR=频段错误"; return 1; }
    band_vars "$b"
    if start_band "$b"; then
        echo "RESULT=OK"
        echo "BAND=$b"
    else
        echo "RESULT=FAIL"
        echo "ERROR=重启失败，已保留原配置文件"
        return 1
    fi
}

do_reset_defaults() {
    echo "正在恢复默认 WiFi：${DEFAULT_WIFI_SSID}"
    if ! do_save 2g "$DEFAULT_WIFI_SSID" "$DEFAULT_WIFI_PASSWORD" "$DEFAULT_2G_CHANNEL" "$DEFAULT_WIFI_MODE"; then
        echo "RESULT=FAIL"
        echo "ERROR=2.4G 默认配置恢复失败"
        return 1
    fi
    sleep 2
    if ! do_save 5g "$DEFAULT_WIFI_SSID" "$DEFAULT_WIFI_PASSWORD" "$DEFAULT_5G_CHANNEL" "$DEFAULT_5G_WIFI_MODE"; then
        echo "RESULT=FAIL"
        echo "ERROR=5G 默认配置恢复失败"
        return 1
    fi
    echo "RESULT=OK"
    echo "DEFAULT_SSID=$DEFAULT_WIFI_SSID"
    echo "DEFAULT_PASSWORD=$DEFAULT_WIFI_PASSWORD"
    echo "DEFAULT_5G_CHANNEL=$DEFAULT_5G_CHANNEL"
}

do_nss() {
    action="$1"
    b=5g
    band_vars "$b"
    stop_band 5g >/dev/null 2>&1
    if [ "$action" = "2" ]; then
        rmmod aic8800D80_fdrv 2>/dev/null
        sleep 1
        modprobe aic8800D80_fdrv nss=2 2>/dev/null
    else
        rmmod aic8800D80_fdrv 2>/dev/null
        sleep 1
        modprobe aic8800D80_fdrv 2>/dev/null
    fi
    sleep 2
    if start_band 5g; then
        echo "RESULT=OK"
        echo "NSS=$(cat /sys/module/aic8800D80_fdrv/parameters/nss 2>/dev/null)"
    else
        echo "RESULT=FAIL"
        echo "ERROR=驱动重载后热点启动失败"
        return 1
    fi
}

case "$1" in
    status) emit_status ;;
    clients) emit_clients ;;
    save) shift; do_save "$@" ;;
    reset-defaults) do_reset_defaults ;;
    enable) shift; do_enable "$@" ;;
    disable) shift; do_disable "$@" ;;
    restart) shift; do_restart "$@" ;;
    nss) shift; do_nss "$@" ;;
    remark) shift; do_remark "$@" ;;
    *)
        echo "RESULT=FAIL"
        echo "ERROR=用法: $0 {status|clients|save|reset-defaults|enable|disable|restart|nss|remark}"
        exit 1
        ;;
esac
