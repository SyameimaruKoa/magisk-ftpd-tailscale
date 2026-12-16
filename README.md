# FTPD Tailscale（Magisk / KernelSU / APatch）

Androidのroot権限で動くBusyBox FTPサーバー。従来の`service.d`方式を、Magisk・KernelSU・APatch共通の管理可能なモジュールに移行しました。

従来のスクリプトは互換性・移行確認用にリポジトリへ残していますが、**新規導入・更新はモジュールZIPをCLIでインストール**してください。

旧スクリプトはAndroid 9 / 15（C330 / SC-52B）で動作確認済み。モジュール版はMagisk＋Android 15（SC-52B、TailscaleはTailSocks rootモード）で実機確認済みです。KernelSU・APatchでの実機動作は未検証です。

## 動作・仕様

| モード | 待受 | 公開先 | 備考 |
| --- | --- | --- | --- |
| `tailscale`（既定） | Tailscale IPv4 `:21` | `/storage/emulated/0` | 読み書き可能 |
| `tailscale`（既定） | Tailscale IPv4 `:2121` | `/` | root権限で読み書き可能 |
| `localhost`（任意） | `127.0.0.1:2121` | `/` | ADBポート転送向け。Tailscale不要 |

- 従来のBusyBox `tcpsvd -vE` + `ftpd -w -A` を継続使用します。接続ごとのラッパーで21/2121番ポートの全FTPセッションを監視します。
- Tailscaleモードでは `tailscale ip -4`、失敗時は`tailscale0`からIPv4を取得します。監視プロセスは `ip monitor address` のnetlinkイベントで `tailscale0` のアドレス変化を受け取った時だけ現在のIPと待受IPを比べます。定期ポーリングはしません（`ip monitor` が使えない環境でのみ60秒間隔の確認へ落とします）。
- IPがまだ無い間は待機状態（説明欄・CLIに「待機中 (Tailscale IP待ち)」）で待ち続け、IPが現れたら自動で待受を始めます。TailSocks rootモードのようにTailscaleが遅れて上がる環境でも、起動直後の一定時間で諦めません。IPが変われば新しいIPで待受し直し、消えれば待受を止めて待機状態へ戻ります。
- Magisk・KernelSU・APatchそれぞれに内蔵されたBusyBoxを自動検出します。追加のBusyBoxパッケージは不要です。
- 起動・停止・ポート21/2121の生存状態をモジュールの説明欄およびCLIに表示します。KernelSUでは対応版なら`override.description`も更新します。管理アプリを開いたままの場合は一覧を再表示してください。
- module管理アプリの有効・無効は通常のモジュール切替です。**アクションボタン**を押してから音量上でFTPを一時停止・再開、音量下でMediaScanを手動実行できます。FTP一時停止は再起動後も維持されます。
- **自動MediaScan**: 21番/2121番のすべてのFTPセッションが終了し、TCP接続も10秒間ゼロのままなら、共有ストレージ（`external_primary`）のスキャンを1回要求します。

FTPは暗号化されないプロトコルです。Tailscaleモードでは、VPN外のインターフェースには待受しません。`2121`番で`/`をroot権限のまま公開するため、Tailnet ACL・端末の安全性には十分注意してください。

## 必要なもの

- [Magisk](https://github.com/topjohnwu/Magisk)、[KernelSU](https://github.com/tiann/KernelSU)、[APatch](https://github.com/bmax121/APatch) のいずれか
- rootシェル（`su`）
- Tailscaleモードでは、別途導入したTailscale本体がカーネル上の`tailscale0`インターフェースを持ち、`tailscale ip -4`が使えること（コマンドが使えなくても`tailscale0`からIPv4を取得します）。対応する形態は次の2つです。
  - [Magisk-Tailscaled](https://github.com/anasfanani/magisk-tailscaled)などのモジュール版tailscaled
  - [TailSocks](https://github.com/bropines/tailsocks)の**rootモード**（Magisk等へCLIラッパーを入れる形態。SC-52Bで確認済み）
- TailSocksの通常のVPN（TUN）モードやSOCKS5プロキシモードでは`tailscale0`が無いため、Tailscaleモードでは待受できません。公式Tailscaleアプリも同様です。その場合はlocalhostモードを使ってください。
- Tailscaleモードでは`/dev/net/tun`（無い場合は後述の修復オプション）
- IPの出現・変更への自動追従には、Android標準の`/system/bin/ip`（iproute2）の`ip monitor address`を使います。使えない環境では60秒間隔の確認へ落とします。

**Tailscale本体の導入は別途必要**です。FTPモジュールはTailscaleデーモンをインストールしません。KernelSU / APatchでは各環境で動作するTailscaleの用意が必要です。TailSocks rootモードのようにTailscaleが起動直後ではなく遅れて上がる形態でも、IPが現れるまで待機して自動で待受を始めます。

## 1. CLIでダウンロード・インストール・更新

`su`が使えるAndroid端末のシェル、または`adb shell`内で実行します。`FTPD-Tailscale.zip`は[統合リリースのLatest](https://github.com/SyameimaruKoa/magisk-ftpd-tailscale/releases/latest)で配布します。同じリリースにMulti-IP版の`Tethering_FTPD_Multi-IP.zip`も収録しています。両者は別々のモジュールZIPであり、必要な方だけをインストールしてください。

### ダウンロード（3つのroot管理方式共通）

```sh
su -c '
    ZIP=/data/local/tmp/FTPD-Tailscale.zip
    URL=https://github.com/SyameimaruKoa/magisk-ftpd-tailscale/releases/latest/download/FTPD-Tailscale.zip

    if [ -x /data/adb/magisk/busybox ]; then
        BB=/data/adb/magisk/busybox
    elif [ -x /data/adb/ksu/bin/busybox ]; then
        BB=/data/adb/ksu/bin/busybox
    else
        BB=/data/adb/ap/bin/busybox
    fi

    "$BB" wget -O "$ZIP" "$URL" || exit 1
    "$BB" unzip -t "$ZIP" || exit 1
    echo "取得・ZIP検証成功: $ZIP"
'
```

### インストール（使っているroot管理方式のコマンドを1つ選ぶ）

Magisk:

```sh
su -c 'magisk --install-module /data/local/tmp/FTPD-Tailscale.zip'
```

KernelSU:

```sh
su -c '/data/adb/ksu/bin/ksud module install /data/local/tmp/FTPD-Tailscale.zip'
```

APatch:

```sh
su -c '/data/adb/ap/bin/apd module install /data/local/tmp/FTPD-Tailscale.zip'
```

インストール・更新に成功したら**端末を再起動**してください。APatch等でCLIインストールが失敗する場合は、管理アプリのモジュールZIPインストール機能を使ってください。

## 2. 旧スクリプトから移行する

**重複待受を防ぐため、古い`service.d`スクリプトを削除してから再起動**します。以下はこのリポジトリで過去に使用していた名前のみを指定しており、ほかのroot起動スクリプトは消しません。

```sh
su -c '
    rm -f \
        /data/adb/service.d/ftpd.sh \
        /data/adb/service.d/android-ftpd.sh \
        /data/adb/service.d/android-ftpd-tailscale.sh \
        /data/adb/service.d/android-ftpd_localhost.sh
'
```

`/data/adb/post-fs-data.d/fix_tun.sh`を使用していた場合は、下記の修復オプションを有効にし、**再起動してtunデバイスが使用可能なことを確認した後**に、旧スクリプトを削除します。

```sh
su -c 'rm -f /data/adb/post-fs-data.d/fix_tun.sh'
```

> 旧スクリプトを消すだけでは、**今動いているFTPプロセスは停止しない**場合があります。モジュール導入後に一度再起動してください。

## 3. 有効・無効・ステータス

管理アプリ（Magisk / KernelSU / APatch）のモジュール画面からモジュール全体を有効化・無効化できます。通常は再起動後に有効・無効が確定します。説明欄の`[FTP: ...]`に現在の状態を表示します。管理アプリの**アクション**ボタンでFTPのみ一時停止・再開できます（アプリ側がアクションボタンに対応している必要があります）。

CLIで状態表示:

```sh
su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh status'
```

CLIでFTPのみ無効化:

```sh
su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh disable'
```

CLIでFTPのみ有効化:

```sh
su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh enable'
```

CLIヘルプ:

```sh
su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh --help'
```

- `enable` / `disable` / アクションはFTP機能のみ切り替えます。管理アプリでモジュール全体を無効化している場合は、そちらの有効化・再起動が必要です。
- FTP停止時には監視中の`tcpsvd`リスナーを停止します。すでに確立しているFTPセッションは終了まで残る場合があります。
- Tailscale IPの出現・変更・消失には監視プロセスが自動追従します。再待受のために`disable`→`enable`は不要です。

### アクションボタンの操作

モジュール管理アプリのアクションボタンを押すと、30秒間だけ音量キーを待ち受けます。

- **音量上**: 従来どおりFTPを一時停止・再開します。既存の`enable`/`disable`/`toggle`コマンドもそのまま使えます。
- **音量下**: AndroidのMediaProviderへ`external_primary`のメディア再スキャンを要求します。転送した写真や動画がGoogleフォト等で見えないときに使用します。

MediaScanは**自動・手動の両方**に対応します。自動では、FTPの制御接続をポート21/2121でまとめて判定し、1台でも接続していれば実行を保留します。最後の切断後に10秒間の無接続状態を確認し、その間に再接続されたら待機時間をやり直します。異常終了したセッションの古い記録は除去します。転送中の手動スキャンは避けてください。端末内の共有ストレージ全体が対象になるため、スキャン中はCPU・ストレージI/Oの負荷が生じる場合があります。

CLIから手動スキャンする場合:

```sh
su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh scan'
```

自動スキャンはFTP接続が一度でも成立した場合に予約され、すべての端末が切断されるまで実行されません。実行失敗時は60秒以上あけて再試行し、最終要求日時と実行結果をモジュールの`run/scan.last`・`run/scan.log`に記録します。`ftpd.sh status`からも最終自動要求日時を確認できます。**FTP接続がOS上で切断済みと判断されない（無応答でTCP接続が残る）場合は、その接続が解放されるまで待機します。**

実行時にAndroidへ走査を要求しますが、要求が正常に返ってもスキャンの完了までは保証しません。動作確認はAndroid 15の`scan_file`のみ実施済みで、`scan_volume`は実機での確認が必要です。

## 4. localhost専用（Tailscaleに依存しない）

旧`android-ftpd_localhost.sh`の機能もモジュールへ移行しました。モジュールの`config.conf`を変更します。

```sh
su -c 'sed -i "s/^MODE=.*/MODE=localhost/" /data/adb/modules/ftpd-tailscale/config.conf'
```

モード変更は監視プロセスが数秒で検知して待受し直します。Tailscaleモードへ戻す場合は`MODE=tailscale`にしてください。

接続するPCでADBポート転送:

```sh
adb forward tcp:2121 tcp:2121
```

転送先は`ftp://127.0.0.1:2121`です。

## 5. `/dev/net/tun`が存在しない場合（任意）

従来の`fix_tun.sh`と同じデバイス作成処理をモジュールの`post-fs-data.sh`から起動できます。既定ではオフです。必要な端末でのみ有効にしてください。

```sh
su -c 'touch /data/adb/modules/ftpd-tailscale/enable_tun_fix'
```

設定後に再起動し、以下で確認します。

```sh
su -c 'ls -lZ /dev/net/tun'
```

無効化する場合（再起動で反映）:

```sh
su -c 'rm -f /data/adb/modules/ftpd-tailscale/enable_tun_fix'
```

## 注意：Android / iOS版VLC

なんとAndroid版やiOS版のVLCには**対応していません**！！！

理由はすべてのフォルダをファイルとして認識するから。使い物にならないってーの。
どうしてもその用途で使いたかったらMiXとかのファイラーでプロキシして再生。

読み込み用のファイルサーバーとしてこれから使うつもりなら、これを使わずにTailscaleのTailDriveを使った方が良いと思います。TailDriveは神。

多数のファイルの書き込み等はあまり安定しないのでFTPを使うのは大いにあり。

## GitHub Release

- **前回そのモジュールを公開したReleaseから変更があったZIPのみ**ビルド・添付します。片方が未更新ならそのZIPは含めません。
- 公開リリースには**Latest**指定を付けます。ただしLatestに両方のZIPがあるとは限りません。
- [Release一覧](https://github.com/SyameimaruKoa/magisk-ftpd-tailscale/releases)から必要なモジュール名のZIPを選んでください。
- ワークフローの手動実行ではMulti-IP版への追加IP設定、ドラフト作成を従来どおり利用できます。追加IPを指定した場合はMulti-IP版をビルドします。ドラフトにはLatest指定を付けません。

## その他の既存コード

- `android-ftpd-tailscale.sh` / `android-ftpd_localhost.sh` / `fix_tun.sh`: 従来方式のスクリプト（既存のコードは残しています）
- `Tethering_FTPD_Multi-IP/`: 別用途のIP指定型モジュール（今回のモジュール化では変更しません）
