# FTPD Tailscale（Magisk / KernelSU / APatch）

Androidのroot権限で動作するBusyBox製FTPサーバーモジュールです。Magisk・KernelSU・APatchの3つのroot管理方式に対応しており、Tailscaleネットワーク（`tailscale0`）または`localhost`上でFTPサーバーを提供します。

## 動作確認状況

| 版 | 確認済み環境 | 未検証環境 |
| :--- | :--- | :--- |
| モジュール版（現行） | Magisk + Android 15（SC-52B / TailSocks rootモード） | KernelSU / APatch |
| 旧 `service.d` スクリプト | Android 9 / 15（C330 / SC-52B） | — |

> **新規導入・更新について**
> 旧スクリプトは互換性・移行確認用にリポジトリへ残していますが、新規導入および更新はモジュールZIP（`FTPD-Tailscale.zip`）を使用してください。

## 公開ポートと仕様

| モード | 待受アドレス・ポート | 公開ディレクトリ | 権限・用途 |
| :--- | :--- | :--- | :--- |
| `tailscale`（既定） | Tailscale IPv4 `:21` | `/storage/emulated/0` | 内部ストレージ（読み書き可） |
| `tailscale`（既定） | Tailscale IPv4 `:2121` | `/` | ルート全体（root権限で読み書き可） |
| `localhost`（任意） | `127.0.0.1:2121` | `/` | ADBポート転送向け（Tailscale不要） |
| 一時ローカル公開（任意） | LAN側IPv4 `:21` のみ | `/storage/emulated/0` | `ftpd-tailscale local` の前景実行中だけ（2121は開かない） |

- **サーバー実装**: 各root管理アプリ内蔵のBusyBoxを自動検出し、`tcpsvd -vE` + `ftpd -w -A` で動作します（追加のBusyBox導入は不要）。
- **IP自動追従**: `tailscale ip -4`（失敗時は`tailscale0`インターフェース）からIPv4を取得します。`ip monitor address`（netlinkイベント）で`tailscale0`の変化を検知したときのみ再待受を行うため、定期ポーリングは発生しません（`ip monitor` 非対応環境のみ60秒間隔へフォールバック）。
- **遅延起動への対応**: 起動直後にTailscale IPが存在しない場合は「待機中 (Tailscale IP待ち)」として待ち続け、IPが付与された時点で自動的に待受を開始します。IPが変更されれば再待受し、消失すれば待機状態へ戻ります。
- **状態表示と操作**: 現在の稼働状態（`[FTP: ...]`）をモジュール管理アプリの説明欄およびCLIに表示します（KernelSU対応版では`override.description`も更新。表示が古い場合は一覧を再読み込みしてください）。管理アプリの**アクションボタン**、または管理コマンド `ftpd-tailscale` から状態確認・FTPの一時停止・モード切替・MediaScan・一時ローカル公開を実行できます。

> **セキュリティに関する注意**
> FTPは通信が暗号化されないプロトコルです。`tailscale`モードではVPN外のインターフェースでは待受しませんが、ポート`2121`は`/`をroot権限のまま公開するため、TailnetのACL設定や端末のセキュリティ管理には十分注意してください。一時ローカル公開（`ftpd-tailscale local`）中は、同じLANの相手が匿名で内部ストレージを読み書きできます。公共Wi-Fiでは使わず、終わったらCtrl+Cで閉じてください。

## 必要なもの

- [Magisk](https://github.com/topjohnwu/Magisk) / [KernelSU](https://github.com/tiann/KernelSU) / [APatch](https://github.com/bmax121/APatch) のいずれか
- rootシェル（`su`）

### Tailscaleモードを使う場合の追加要件

本モジュールはTailscale本体をインストールしません。別途、カーネル上に`tailscale0`インターフェースを持つTailscale環境が必要です。

- **対応している形態**
  - [Magisk-Tailscaled](https://github.com/anasfanani/magisk-tailscaled) などのモジュール版 `tailscaled`
  - [TailSocks](https://github.com/bropines/tailsocks) の **rootモード**（Magisk等へCLIラッパーを導入する形態 / SC-52Bで確認済み）
- **非対応の形態**
  - TailSocksの通常のVPN（TUN）モード・SOCKS5プロキシモード、およびGoogle Play等の公式Tailscaleアプリは`tailscale0`を持たないため、`tailscale`モードでは待受できません。これらを使う場合は後述の **`localhost`モード** を利用してください。
- **その他**
  - `/dev/net/tun` デバイス（存在しない場合は後述の修復オプションを有効化）
  - `/system/bin/ip`（iproute2の`ip monitor address`によるIP自動追従に使用。非対応環境では60秒間隔の確認にフォールバック）

## 1. インストール・更新（CLI）

`su`が使える端末シェル、または`adb shell`から実行します。モジュールZIPは[統合リリースのLatest](https://github.com/SyameimaruKoa/magisk-ftpd-tailscale/releases/latest)で配布しています（Multi-IP版 `Tethering_FTPD_Multi-IP.zip` とは別モジュールのため、必要な方のみ導入してください）。

### ZIPのダウンロードと検証（共通）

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

### モジュールのインストール（環境に合わせて1つ選択）

**Magisk:**

```sh
su -c 'magisk --install-module /data/local/tmp/FTPD-Tailscale.zip'
```

**KernelSU:**

```sh
su -c '/data/adb/ksu/bin/ksud module install /data/local/tmp/FTPD-Tailscale.zip'
```

**APatch:**

```sh
su -c '/data/adb/ap/bin/apd module install /data/local/tmp/FTPD-Tailscale.zip'
```

インストール・更新後は**端末を再起動**してください。CLIでの導入が失敗する場合は、各管理アプリのZIPインストール機能から導入してください。

## 2. 基本操作・状態確認

### 管理アプリからの操作

- **モジュール全体の有効・無効**: 管理アプリのモジュール一覧から切り替えます（反映には再起動が必要です）。
- **アクションボタン（FTP一時停止 / MediaScan）**: 対応する管理アプリでアクションボタンを押すと、**30秒間**音量キーの入力を待ち受けます。
  - **音量上**: FTPのみ一時停止・再開（状態は再起動後も維持されます）
  - **音量下**: 共有ストレージ（`external_primary`）のMediaScanを手動実行
  - 選択中は音量キーの入力デバイスを排他取得するため、キーはAndroidへ届かず音量自体が変わりません（arm64/arm対応。それ以外の環境では`getevent`観測へフォールバックし、変わった音量を選択前の値へ戻します）。

### CLIからの操作

モジュール有効時は管理コマンド `ftpd-tailscale` が `/system/bin` へ配置されます（導入・更新後の再起動で有効）。rootシェルでは `ftpd-tailscale status` のように直接実行できます。

| 操作 | コマンド |
| :--- | :--- |
| 状態・待受アドレスの確認 | `su -c 'ftpd-tailscale status'` |
| FTPのみ一時停止 | `su -c 'ftpd-tailscale disable'` |
| FTPのみ再開 | `su -c 'ftpd-tailscale enable'` |
| 一時停止・再開のトグル | `su -c 'ftpd-tailscale toggle'` |
| モード確認・切替 | `su -c 'ftpd-tailscale mode'` / `su -c 'ftpd-tailscale mode localhost'` |
| 一時ローカル公開（前景、21のみ） | `su -c 'ftpd-tailscale local'` |
| MediaScanの手動実行 | `su -c 'ftpd-tailscale scan'` |
| ヘルプ表示 | `su -c 'ftpd-tailscale --help'` |

- `enable` / `disable` / アクションボタンはFTP機能のみを切り替えます。モジュール自体を無効化している場合は管理アプリから有効化・再起動してください（無効時はコマンドも配置されません）。
- FTP停止時は`tcpsvd`リスナーを停止しますが、すでに確立済みのセッションは終了まで残る場合があります。
- Tailscale IPの変化には監視プロセスが自動追従するため、再待受のために`disable`→`enable`を実行する必要はありません。
- 従来の `su -c 'sh /data/adb/modules/ftpd-tailscale/ftpd.sh status'` 形式も引き続き使えます。

## 3. モード切替（`localhost`専用モード）と一時ローカル公開

Tailscaleを使わず、USBデバッグ（ADBポート転送）経由でPCから接続したい場合は、`localhost`モードへ変更します。監視プロセスが数秒以内に検知して待受を切り替えます。

```sh
# localhostモードへ変更
su -c 'ftpd-tailscale mode localhost'

# tailscaleモードへ戻す場合
su -c 'ftpd-tailscale mode tailscale'
```

PC側で以下を実行し、`ftp://127.0.0.1:2121` へ接続してください。

```sh
adb forward tcp:2121 tcp:2121
```

### 一時的にLANへ公開する（`local`）

同じLANのPC等から一時的に接続したい場合は、ターミナルで前景実行します。裏では動かさず、そのターミナルを占有します。

```sh
su -c 'ftpd-tailscale local'
# IPを明示する場合: su -c 'ftpd-tailscale local 192.168.1.10'
# --local / --local=192.168.1.10 形式も可
```

- LAN側IPv4（Wi-Fi／有線／テザリング。モバイル回線と`tailscale0`は除く）の**21のみ**で内部ストレージを公開します。2121（ルート全体）は開きません。
- 既存のTailscale／localhost待受と設定（`config.conf`）は変更しません。FTP一時停止中でも、明示実行すれば開きます。
- **Ctrl+C**またはターミナル終了で閉じます。再起動後も残りません。
- 接続先は実行時に表示される `ftp://<LAN IP>:21/` です。同じLANの相手は匿名で読み書きできるため、公共Wi-Fiでは使わないでください。

## 4. MediaScan（メディア再スキャン）

FTPで転送した写真や動画をGoogleフォト等へ反映させるため、AndroidのMediaProviderへ`external_primary`のスキャン要求を送ります（手動・自動の両方に対応）。

- **自動MediaScanの動作**
  - FTP接続が一度でも成立すると自動スキャンが予約されます。
  - ポート21/2121のセッションとTCP接続を監視し、**全クライアントが切断されてから10秒間の無接続状態**を確認すると1回実行します（途中で再接続された場合はタイマーをやり直します）。
  - 実行失敗時は60秒以上あけて再試行し、最終完了日時とログをモジュール内の `run/scan.last` / `run/scan.log` に記録します（`ftpd.sh status`でも確認可能）。
  - OS上で無応答のTCP接続が残っている場合は、その接続が解放されるまで待機します。
- **注意点**
  - 共有ストレージ全体が対象となるため、実行中はCPU・ストレージI/O負荷が発生します。ファイル転送中の手動実行は避けてください。
  - `scan_volume`は同期実行です。走査が終わるまでコマンドは返らず、正常応答が返った時点でMediaScanは完了しています（Android 15実機で確認済み）。

## 5. オプション：`/dev/net/tun` の自動作成

Tailscaleの動作に必要な`/dev/net/tun`が存在しない端末向けに、旧`fix_tun.sh`相当の処理を`post-fs-data.sh`から実行できます（既定は無効）。

```sh
# 有効化（再起動後に反映）
su -c 'touch /data/adb/modules/ftpd-tailscale/enable_tun_fix'

# 再起動後の確認
su -c 'ls -lZ /dev/net/tun'

# 無効化（再起動後に反映）
su -c 'rm -f /data/adb/modules/ftpd-tailscale/enable_tun_fix'
```

## 6. 旧スクリプトからの移行

以前の`service.d` / `post-fs-data.d`方式から移行する場合は、**重複待受を防ぐため**に本リポジトリ由来の旧スクリプトを削除し、モジュール導入後に再起動してください（他のスクリプトは削除されません）。

```sh
su -c '
    rm -f \
        /data/adb/service.d/ftpd.sh \
        /data/adb/service.d/android-ftpd.sh \
        /data/adb/service.d/android-ftpd-tailscale.sh \
        /data/adb/service.d/android-ftpd_localhost.sh
'
```

`/data/adb/post-fs-data.d/fix_tun.sh`を使用していた場合は、上記「5. `/dev/net/tun` の自動作成」を有効にして再起動し、`/dev/net/tun`が使用可能なことを確認したうえで削除してください。

```sh
su -c 'rm -f /data/adb/post-fs-data.d/fix_tun.sh'
```

> 旧スクリプトの削除だけでは実行中のFTPプロセスは停止しないため、削除・導入後は必ず端末を再起動してください。

## 既知の制限・Tips

- **Android / iOS版 VLC について**: VLCはすべてのフォルダをファイルとして誤認するため正常に利用できません。FTP経由で再生したい場合は、MiXplorerなどのファイラーアプリをプロキシとして経由してください。
- **TailDriveとの使い分け**: 読み込み専用のファイルサーバーとして使う場合は、Tailscale公式の **TailDrive** の利用をおすすめします。一方で、大量のファイルを書き込む用途ではFTPの方が安定して動作します。

## リポジトリ構成とリリース仕様

- `module/`: `FTPD-Tailscale.zip` としてパッケージングされるメインモジュール
- `Tethering_FTPD_Multi-IP/`: 別用途のIP指定型モジュール（`Tethering_FTPD_Multi-IP.zip`）
- `android-ftpd-tailscale.sh` / `android-ftpd_localhost.sh` / `fix_tun.sh`: 従来方式のスクリプト（互換・参照用）

### GitHub Releases について

- 前回公開したReleaseから変更があったモジュールのZIPのみをビルド・添付するため、**Latestリリースに両方のZIPが揃っているとは限りません**。目当てのZIPがない場合は[Release一覧](https://github.com/SyameimaruKoa/magisk-ftpd-tailscale/releases)から該当バージョンを選択してください。
- ワークフローの手動実行では、Multi-IP版への追加IP指定やドラフトリリース作成（Latest対象外）を利用できます。
