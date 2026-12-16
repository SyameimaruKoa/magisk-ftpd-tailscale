#!/system/bin/sh
# 下部の show_help() を参照。
MODDIR=${0%/*}
RUNDIR="$MODDIR/run"
PID_MONITOR="$RUNDIR/monitor.pid"
DESCRIPTION='FTP (Tailscale/localhost、21: 内部ストレージ / 2121: ルート)。アクション: 音量上でFTP切替、音量下でMediaScan。'

# 管理方式に応じて各マネージャー内蔵のBusyBoxを利用する。
find_busybox() {
    if [ "${APATCH:-}" = true ] && [ -x /data/adb/ap/bin/busybox ]; then
        BBOX=/data/adb/ap/bin/busybox
    elif [ "${KSU:-}" = true ] && [ -x /data/adb/ksu/bin/busybox ]; then
        BBOX=/data/adb/ksu/bin/busybox
    elif [ -x /data/adb/magisk/busybox ]; then
        BBOX=/data/adb/magisk/busybox
    elif [ -x /data/adb/ksu/bin/busybox ]; then
        BBOX=/data/adb/ksu/bin/busybox
    elif [ -x /data/adb/ap/bin/busybox ]; then
        BBOX=/data/adb/ap/bin/busybox
    else
        BBOX=$(command -v busybox 2>/dev/null)
    fi
    [ -n "$BBOX" ] && [ -x "$BBOX" ]
}

# 信頼済みのmodule/config.confだけからMODEを読み出す（コードとして実行しない）。
get_mode() {
    MODE=$($BBOX sed -n 's/^MODE=//p' "$MODDIR/config.conf" 2>/dev/null | $BBOX tail -n 1 | $BBOX tr -d '\r')
    case "$MODE" in
        tailscale|localhost) ;;
        *) MODE=tailscale ;;
    esac
}

# 過去に使ったPIDを別のプロセスと取り違えないようコマンドラインを確認する。
valid_pid() {
    PID="$1"
    EXPECTED="$2"
    case "$PID" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ -r "/proc/$PID/cmdline" ] || return 1
    CMDLINE=$($BBOX tr '\000' ' ' < "/proc/$PID/cmdline" 2>/dev/null)
    case "$CMDLINE" in
        *"$EXPECTED"*) return 0 ;;
    esac
    return 1
}

ftpd_alive() {
    PORT="$1"
    [ -r "$RUNDIR/$PORT.pid" ] && [ -r "$RUNDIR/bind.ip" ] || return 1
    PID=$(cat "$RUNDIR/$PORT.pid")
    BIND_IP=$(cat "$RUNDIR/bind.ip")
    valid_pid "$PID" "tcpsvd -vE $BIND_IP $PORT "
}

monitor_alive() {
    [ -r "$PID_MONITOR" ] || return 1
    PID=$(cat "$PID_MONITOR")
    valid_pid "$PID" "$MODDIR/ftpd.sh monitor"
}

stop_servers() {
    if [ -f "$RUNDIR/bind.ip" ]; then
        for PORT in 21 2121; do
            if ftpd_alive "$PORT"; then
                kill "$(cat "$RUNDIR/$PORT.pid")" 2>/dev/null
            fi
        done
    fi
    rm -f "$RUNDIR/21.pid" "$RUNDIR/2121.pid" "$RUNDIR/bind.ip" "$RUNDIR/starting"
}

get_tail_ip() {
    # デーモン停止中にCLIが固まっても監視ループを止めない。
    # TERMを無視するCLIでも確実に終わるようKILLで打ち切る（読み取り専用の問い合わせ）。
    TAIL_IP=$($BBOX timeout -s KILL 3 tailscale ip -4 2>/dev/null | $BBOX sed -n '1p')
    if [ -z "$TAIL_IP" ]; then
        TAIL_IP=$($BBOX ip -4 addr show tailscale0 2>/dev/null | $BBOX grep 'inet ' | $BBOX awk '{print $2}' | $BBOX cut -d/ -f1 | $BBOX sed -n '1p')
    fi
    # 不正な待受アドレスをBusyBoxに渡さない。
    case "$TAIL_IP" in
        ''|*[!0-9.]*) TAIL_IP='' ;;
    esac
}

start_servers() {
    get_mode
    rm -f "$RUNDIR/timeout"
    touch "$RUNDIR/starting"
    if [ "$MODE" = localhost ]; then
        BIND_IP=127.0.0.1
    else
        # IPがまだ無ければ待機状態で戻り、監視ループが定期的に再試行する。
        # TailSocks rootモードのようにTailscaleが遅れて上がる環境でも、
        # 起動直後の一定時間で諦めないための形。
        get_tail_ip
        BIND_IP="$TAIL_IP"
        if [ -z "$BIND_IP" ]; then
            touch "$RUNDIR/timeout"
            rm -f "$RUNDIR/starting"
            return 1
        fi
    fi

    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] || [ -f "$MODDIR/paused" ]; then
        rm -f "$RUNDIR/starting"
        return 1
    fi
    echo "$BIND_IP" > "$RUNDIR/bind.ip"
    if [ "$MODE" = tailscale ]; then
        "$BBOX" tcpsvd -vE "$BIND_IP" 21 "$MODDIR/ftpd-session.sh" "$BBOX" /storage/emulated/0 >/dev/null 2>&1 &
        echo "$!" > "$RUNDIR/21.pid"
    fi
    "$BBOX" tcpsvd -vE "$BIND_IP" 2121 "$MODDIR/ftpd-session.sh" "$BBOX" / >/dev/null 2>&1 &
    echo "$!" > "$RUNDIR/2121.pid"
    rm -f "$RUNDIR/starting"
}

# 現在のモードで待受すべきIP。Tailscale IPが無ければ空。
desired_bind_ip() {
    get_mode
    if [ "$MODE" = localhost ]; then
        DESIRED_IP=127.0.0.1
    else
        get_tail_ip
        DESIRED_IP="$TAIL_IP"
    fi
}

get_status() {
    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
        STATUS='無効 (モジュール管理画面)'
    elif [ -f "$MODDIR/paused" ]; then
        STATUS='停止中 (FTP一時停止)'
    elif [ -f "$RUNDIR/starting" ]; then
        STATUS='起動中 (Tailscale IP待機)'
    elif [ -f "$RUNDIR/timeout" ]; then
        STATUS='待機中 (Tailscale IP待ち)'
    elif [ -f "$RUNDIR/bind.ip" ]; then
        get_mode
        if [ "$MODE" = localhost ]; then
            if ftpd_alive 2121; then
                STATUS='動作中 (127.0.0.1:2121)'
            else
                STATUS='停止中 (FTPプロセス終了)'
            fi
        elif ftpd_alive 21 && ftpd_alive 2121; then
            STATUS="動作中 ($(cat "$RUNDIR/bind.ip"):21,2121)"
        elif ftpd_alive 21 || ftpd_alive 2121; then
            STATUS='一部動作中 (ポートの競合などを確認)'
        else
            STATUS='停止中 (FTPプロセス終了)'
        fi
    elif ! monitor_alive; then
        STATUS='停止中 (起動サービスなし / 再起動待ち)'
    else
        STATUS='起動待ち'
    fi
}

publish_status() {
    get_status
    NEW_DESC="[FTP: $STATUS] $DESCRIPTION"
    OLD_DESC=$(cat "$RUNDIR/description" 2>/dev/null)
    if [ "$OLD_DESC" = "$NEW_DESC" ]; then
        return
    fi
    echo "$NEW_DESC" > "$RUNDIR/description"
    "$BBOX" sed -i "s|^description=.*|description=$NEW_DESC|" "$MODDIR/module.prop" 2>/dev/null
    # KernelSU新バージョンではmodule.propよりoverride.descriptionが優先される。
    if [ "${KSU:-}" = true ]; then
        if command -v ksud >/dev/null 2>&1; then
            ksud module config set override.description "$NEW_DESC" >/dev/null 2>&1 || true
        elif [ -x /data/adb/ksu/bin/ksud ]; then
            /data/adb/ksu/bin/ksud module config set override.description "$NEW_DESC" >/dev/null 2>&1 || true
        fi
    fi
}

# 両ポートのFTPセッションと確立中のTCP接続をまとめて調べる。
ftp_sessions_active() {
    for SESSION_FILE in "$RUNDIR"/sessions/*.pid; do
        [ -f "$SESSION_FILE" ] || continue
        SESSION_PID=${SESSION_FILE##*/}
        SESSION_PID=${SESSION_PID%.pid}
        if valid_pid "$SESSION_PID" "$MODDIR/ftpd-session.sh"; then
            return 0
        fi
        rm -f "$SESSION_FILE"
    done

    # tcpsvdが受け付けてからセッション登録されるまでの隙間も検知する。
    # LISTEN(0A)、TIME_WAIT(06)、CLOSE(07)は切断済みとして扱う。
    [ -r /proc/net/tcp ] || return 0
    "$BBOX" awk '
        NR > 1 && $2 ~ /:(0015|0849)$/ && $4 != "0A" && $4 != "06" && $4 != "07" {
            active=1
            exit
        }
        END { exit(active ? 0 : 1) }
    ' /proc/net/tcp
    [ "$?" -ne 1 ]
}

# 現在のTailscale IP（またはlocalhost）と待受IPを比べ、違えば待受し直す。
# IPが現れたら待受を始め、変わったら新しいIPで待受し直し、
# 消えたら待受を止めて待機状態へ戻る。
reconcile_bind() {
    desired_bind_ip
    CURRENT_IP=$(cat "$RUNDIR/bind.ip" 2>/dev/null)
    if [ -z "$DESIRED_IP" ]; then
        if [ -n "$CURRENT_IP" ]; then
            stop_servers
        fi
        touch "$RUNDIR/timeout"
    elif [ "$DESIRED_IP" != "$CURRENT_IP" ]; then
        stop_servers
        start_servers
    fi
}

# tailscale0のアドレス変化をnetlinkイベントで受け、印だけ付ける。
# 定期的にtailscale CLIを叩くポーリングはしない。
start_ip_watcher() {
    ip monitor address 2>/dev/null | while IFS= read -r LINE; do
        case "$LINE" in
            *tailscale0*) touch "$RUNDIR/ip-event" ;;
        esac
    done &
    WATCHER_PID=$!
    WATCHER_STARTED_TICK="$TICK"
}

monitor() {
    if ! find_busybox; then
        echo 'BusyBoxが見つかりません' >&2
        return 1
    fi
    mkdir -p "$RUNDIR"
    if monitor_alive; then
        return 0
    fi
    echo "$$" > "$PID_MONITOR"
    if [ -f "$RUNDIR/scan.running" ]; then
        touch "$RUNDIR/scan.pending"
        rm -f "$RUNDIR/scan.running"
    fi
    LAST_ENABLED=0
    QUIET_SINCE=0
    NEXT_SCAN_RETRY=0
    TICK=0
    WATCHER_PID=''
    WATCHER_STARTED_TICK=0
    # ip monitorが使える環境ではイベント駆動のみ。使えない環境だけ
    # 60秒間隔の確認へ落とす（監視プロセスが即死した場合も同様）。
    if command -v ip >/dev/null 2>&1; then
        IP_WATCH=1
        start_ip_watcher
    else
        IP_WATCH=0
    fi
    touch "$RUNDIR/config.seen"
    while :; do
        TICK=$((TICK + 1))
        if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] || [ -f "$MODDIR/paused" ]; then
            if [ "$LAST_ENABLED" -eq 1 ]; then
                stop_servers
            fi
            LAST_ENABLED=0
        elif [ "$LAST_ENABLED" -eq 0 ]; then
            LAST_ENABLED=1
            rm -f "$RUNDIR/ip-event"
            touch "$RUNDIR/config.seen"
            stop_servers
            if ! start_servers; then
                if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] || [ -f "$MODDIR/paused" ]; then
                    LAST_ENABLED=0
                fi
            fi
        elif [ "$IP_WATCH" -eq 1 ]; then
            if ! kill -0 "$WATCHER_PID" 2>/dev/null; then
                if [ $((TICK - WATCHER_STARTED_TICK)) -lt 3 ]; then
                    # 起動直後に死ぬならip monitor非対応とみなす。
                    IP_WATCH=0
                else
                    start_ip_watcher
                    reconcile_bind
                fi
            elif [ -f "$RUNDIR/ip-event" ] || [ "$MODDIR/config.conf" -nt "$RUNDIR/config.seen" ]; then
                # アドレス削除→追加のような連続イベントを1回にまとめる。
                sleep 1
                rm -f "$RUNDIR/ip-event"
                touch "$RUNDIR/config.seen"
                reconcile_bind
            fi
        elif [ $((TICK % 30)) -eq 0 ] || [ "$MODDIR/config.conf" -nt "$RUNDIR/config.seen" ]; then
            touch "$RUNDIR/config.seen"
            reconcile_bind
        fi
        # 全クライアントの切断後、10秒間セッションとTCP接続がゼロならスキャンする。
        if [ -f "$RUNDIR/scan.pending" ]; then
            if ftp_sessions_active; then
                QUIET_SINCE=0
            else
                NOW=$(date +%s)
                if [ "$QUIET_SINCE" -eq 0 ]; then
                    QUIET_SINCE="$NOW"
                elif [ $((NOW - QUIET_SINCE)) -ge 10 ] && [ "$NOW" -ge "$NEXT_SCAN_RETRY" ]; then
                    if ! ftp_sessions_active && mv "$RUNDIR/scan.pending" "$RUNDIR/scan.running" 2>/dev/null; then
                        if ftp_sessions_active; then
                            touch "$RUNDIR/scan.pending"
                        elif scan_media > "$RUNDIR/scan.log" 2>&1; then
                            date '+%Y-%m-%d %H:%M:%S' > "$RUNDIR/scan.last"
                            NEXT_SCAN_RETRY=0
                        else
                            touch "$RUNDIR/scan.pending"
                            NEXT_SCAN_RETRY=$((NOW + 60))
                        fi
                        rm -f "$RUNDIR/scan.running"
                    fi
                    QUIET_SINCE=0
                fi
            fi
        else
            QUIET_SINCE=0
        fi
        publish_status
        sleep 2
    done
}

print_status() {
    if ! find_busybox; then
        echo 'FTP: BusyBoxが見つかりません'
        return 1
    fi
    mkdir -p "$RUNDIR"
    get_mode
    get_status
    printf 'モジュール: %s\nFTP: %s\nモード: %s\n' "$MODDIR" "$STATUS" "$MODE"
    if [ "$MODE" = tailscale ]; then
        echo '21/tcp  -> /storage/emulated/0'
        echo '2121/tcp -> /'
    else
        echo '127.0.0.1:2121/tcp -> /'
    fi
    if [ -f "$RUNDIR/scan.pending" ]; then
        echo '自動MediaScan: 全FTP接続の切断と10秒間の無接続待ち'
    fi
    if [ -f "$RUNDIR/scan.last" ]; then
        printf '最終自動MediaScan要求: %s\n' "$(cat "$RUNDIR/scan.last")"
    fi
}

flip_pause() {
    if [ -f "$MODDIR/disable" ]; then
        echo 'モジュールが無効です。管理アプリで有効にして再起動してください。'
        return 1
    fi
    if [ -f "$MODDIR/paused" ]; then
        rm -f "$MODDIR/paused"
        echo 'FTPを有効化しました。'
    else
        touch "$MODDIR/paused"
        echo 'FTPを無効化しました。'
    fi
    sleep 3
    print_status
}

# 手動実行および全FTPセッション切断後の自動実行で共用する。
scan_media() {
    echo '共有ストレージ(external_primary)のMediaScanを要求するのじゃ。'
    RESULT=$(/system/bin/content call --uri content://media --method scan_volume --arg external_primary 2>&1)
    RESULT_CODE=$?
    if [ "$RESULT_CODE" -ne 0 ]; then
        printf 'MediaScanの要求に失敗: %s\n' "$RESULT" >&2
        return 1
    fi
    case "$RESULT" in
        'Result: Bundle['*)
            echo 'MediaScanを要求したぞ。実際の走査はAndroid側で続行されるのじゃ。'
            ;;
        *)
            printf 'MediaProviderから正常な応答がなかった: %s\n' "$RESULT" >&2
            return 1
            ;;
    esac
}

show_help() {
    cat <<'HELP'
使い方: ftpd.sh <コマンド>

コマンド:
    status      現在のFTP稼働状態、待受アドレスと公開ディレクトリを表示
    enable      FTPを有効化（モジュール全体の無効化は解除しない）
    disable     FTPを停止（設定は再起動後も保持）
    toggle      FTPの有効/無効を切り替え、状態を表示
    scan        共有ストレージのMediaScanを即時に手動実行（自動スキャンとは独立）
    monitor     起動時の監視プロセスを開始（service.sh専用）
    -h, --help  このヘルプを表示

設定:
    config.conf の MODE=tailscale または MODE=localhost
    モード変更は監視プロセスが数秒で検知して待受し直す。
    モジュール管理画面の無効化は別途行い、再起動後も無効状態を保持する。
HELP
}

case "$1" in
    monitor)
        monitor
        ;;
    status)
        print_status
        ;;
    enable)
        rm -f "$MODDIR/paused"
        echo 'FTP有効化を要求しました。起動サービスが動作していない場合は再起動してください。'
        ;;
    disable)
        touch "$MODDIR/paused"
        echo 'FTP無効化を要求しました。'
        ;;
    toggle)
        flip_pause
        ;;
    scan)
        scan_media
        ;;
    -h|--help|'')
        show_help
        ;;
    *)
        echo "不明な引数: $1" >&2
        show_help
        exit 2
        ;;
esac
