#!/system/bin/sh
# Magisk・KernelSU・APatchのアクションボタンからのみ音量キー操作を受け付ける。
# 下部のshow_help()を参照。
MODDIR=${0%/*}

show_help() {
    cat <<'HELP'
使い方: action.sh [--help]

モジュール管理アプリのアクションボタンを押した後、30秒以内に音量キーを押す。
    音量上: FTPのみ一時停止・再開（従来のtoggle）
    音量下: 共有ストレージ(external_primary)のMediaStore再スキャンを要求
選択中は音量キー自体がAndroidへ届かず、音量は変わらぬ。

スキャンは手動実行に加え、全FTPクライアント切断後10秒間の無接続を確認すると自動実行する。
FTPの状態確認・切替はftpd.sh status/enable/disable/toggleからも実行できる。

オプション:
    -h, --help  このヘルプを表示
HELP
}

case "${1:-}" in
    -h|--help)
        show_help
        exit 0
        ;;
    '')
        ;;
    *)
        show_help >&2
        exit 2
        ;;
esac

BBOX=''
for CANDIDATE in /data/adb/magisk/busybox /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox; do
    if [ -x "$CANDIDATE" ]; then
        BBOX="$CANDIDATE"
        break
    fi
done
if [ -z "$BBOX" ] || [ ! -x /system/bin/getevent ]; then
    echo 'BusyBoxかgeteventが見つからぬ。' >&2
    exit 1
fi

# 本命はkeycheck: 音量キーのデバイスを排他取得するので、
# キーはAndroidへ届かず音量自体が変わらぬ。
# 使えぬ環境ではgetevent観測へ落ちるが、そちらはキー自体が
# Androidへ届いて音量が変わるため、選択前後で戻す。
# 対象は通話・システム・着信・メディア・アラーム・通知。
VOL_STREAMS='0 1 2 3 4 5'
save_volumes() {
    [ -x /system/bin/cmd ] || return 0
    for STREAM in $VOL_STREAMS; do
        VOL=$(/system/bin/cmd media_session volume --stream "$STREAM" --get 2>/dev/null \
            | "$BBOX" sed -n 's/.*volume is \([0-9][0-9]*\).*/\1/p')
        eval "SAVED_VOL_$STREAM=\$VOL"
    done
}
restore_volumes() {
    [ -x /system/bin/cmd ] || return 0
    for STREAM in $VOL_STREAMS; do
        eval "VOL=\$SAVED_VOL_$STREAM"
        case "$VOL" in
            ''|*[!0-9]*) continue ;;
        esac
        /system/bin/cmd media_session volume --stream "$STREAM" --set "$VOL" >/dev/null 2>&1
    done
}

KEYCHECK=''
case "$(uname -m)" in
    aarch64) KEYCHECK="$MODDIR/keycheck-arm64" ;;
    armv7l|armv8l) KEYCHECK="$MODDIR/keycheck-arm" ;;
esac
[ -n "$KEYCHECK" ] && [ -x "$KEYCHECK" ] || KEYCHECK=''

# keycheckが無い環境では、選択前に音量を控えておく。
[ -z "$KEYCHECK" ] && save_volumes

echo '音量上: FTPの一時停止・再開'
echo '音量下: 共有ストレージのMediaScan'
echo '30秒以内に選択するのじゃ。'

if [ -n "$KEYCHECK" ]; then
    "$KEYCHECK"
    case $? in
        42)
            "$MODDIR/ftpd.sh" toggle
            exit $?
            ;;
        41)
            "$MODDIR/ftpd.sh" scan
            exit $?
            ;;
        0)
            echo '時間切れじゃ。変更なし。'
            exit 1
            ;;
        *)
            # 排他取得できなかった。getevent観測へ落とす。
            save_volumes
            ;;
    esac
fi

DEADLINE=$(($(date +%s) + 30))
while [ "$(date +%s)" -lt "$DEADLINE" ]; do
    # 監視はアクション操作中のみ。-c 1でイベントごとに確実に終了させる。
    EVENT=$( ("$BBOX" timeout 1 /system/bin/getevent -qlc 1) 2>/dev/null )
    case "$EVENT" in
        *KEY_VOLUMEUP*DOWN*)
            restore_volumes
            # 長押しのリピートで再度変わる分も戻す。
            (sleep 1; restore_volumes) &
            "$MODDIR/ftpd.sh" toggle
            exit $?
            ;;
        *KEY_VOLUMEDOWN*DOWN*)
            restore_volumes
            (sleep 1; restore_volumes) &
            "$MODDIR/ftpd.sh" scan
            exit $?
            ;;
    esac
done

echo '時間切れじゃ。変更なし。'
exit 1
