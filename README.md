# ops-nixos-gateway

宅内エージェントクラスタの独立したゲートウェイ gw0 を NixOS で構成するリポジトリ。ISO に事前ビルドした OS を含め、初代 LIVA へオフライン導入し、以後は Git と NixOS で構成を更新する。gw0 は人間が管理し、DHCP/PXE は c0 が担当する。

現在は M2 第2工程まで受入済み（宅内からの管理 SSH、双方向の転送拒否）。後続のルーティング・NAT・隔離検証は [ロードマップ](docs/roadmap.md) を参照。**M4 の総合隔離受入までクラスタを接続して運用しない。**

## 1. ISO 作成

x86-64 Linux コンテナを実行できる Docker / Compose、GNU Make、Internet 接続、十分なディスク空き容量が必要。ホストへの Nix 導入は不要。VM 試験には KVM、公開鍵入力試験にはホストの ssh-keygen が必要。コンテナ内 Nix sandbox は無効のため、信頼できる checkout のみビルドする。

### 設定

初回はリポジトリ直下で `.env.example` を `.env` にコピーし、実機に合わせて編集する。既存の .env があれば上書きせず内容を確認する。

```sh
cp .env.example .env
```

| 項目 | 既定値 | 説明 |
|---|---|---|
| GW0_UPLINK | wlan0 | 無線 NIC |
| GW0_DOWNLINK | eth0 | 有線 NIC（初代 LIVA 実測: enp3s0） |
| GW0_SSID | offline-build-placeholder | 実際の Wi-Fi SSID に変更 |
| GW0_DISK | /dev/mmcblk0 | 導入対象 eMMC（初代 LIVA 実測: /dev/mmcblk1）。毎回実機で確認 |
| GW0_UPLINK_ADDRESS | 192.168.1.7 | 宅内 LAN 側の IPv4 |
| GW0_UPLINK_PREFIX_LENGTH | 24 | 宅内 LAN のプレフィックス長 |
| GW0_UPLINK_GATEWAY | 192.168.1.1 | 上流ルータ |
| GW0_NAMESERVERS | 上流ルータの IPv4 | 複数指定は空白区切り |
| GW0_DOWNLINK_ADDRESS | 10.10.0.1 | クラスタ LAN 側の IPv4 |
| GW0_DOWNLINK_PREFIX_LENGTH | 24 | クラスタ LAN のプレフィックス長 |
| GW0_ALLOW_EMPTY_KEYS | 0 | 1 は鍵なし ISO の生成試験専用（導入不可） |

SSID は ASCII 英数字、空白、ドット、アンダースコア、ハイフン（32文字以内）。IPv4 のプレフィックス長は 1–30、両 LAN は重複不可。クラスタ LAN を変更する場合は c0 と宅内ルータの静的経路も整合させる。

リポジトリ直下の `authorized_keys` に管理端末の **Ed25519 公開鍵（.pub）** を1行1鍵で記載する。鍵オプションなしの形式とし、実機向けには1本以上必要。`.env` と `authorized_keys` は Git 管理外。PSK・秘密鍵は指定しない。

### テスト・ビルド

```sh
make test && make iso
```

個別試験は `make test-config`（設定評価）、`make test-keys`（鍵入力）、`make test-vm`（既定の IP）、`make test-vm-alt`（別の IP）。詳細は [VM 試験](docs/vm-test.md)。`make help` で一覧を表示できる。

`make iso` は名前付き Git ブランチのコミット済み HEAD（完全な Git 履歴が必要）をビルドする。未コミットの変更は含まれない。Make を使わない場合は `docker compose run --rm build`。

成果物は `dist/gw-installer.iso` と `dist/gw-installer.iso.sha256`。

```sh
(cd dist && sha256sum -c gw-installer.iso.sha256)
```

USB メモリへの書き込みは DD（raw image）方式を使用する。書き込み先を必ず確認する。詳細は [ISO ビルド・起動](docs/iso-build-notes.md#usb-作成と起動)。

## 2. ISO インストール

以下の IP は既定値の例。変更した場合は読み替える。

1. 有線 LAN を抜き、宅内 LAN 側 IP が使用中でないことを確認し、USB から UEFI 起動する。Live のローカルコンソールで Wi-Fi に接続し、表示された指示に従い WPA2 パスフレーズを入力する。

   ```sh
   sudo gw0-wifi
   sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

2. 管理 PC から、Live のホスト鍵指紋を照合して SSH 接続する。再導入時に既存のホスト鍵と異なる場合は、意図した変更であることを確認してから旧登録を `ssh-keygen -R 192.168.1.7` で削除する。

   ```sh
   ssh user1@192.168.1.7
   ```

3. SSH 接続先で非破壊の事前検査を実行する。失敗した場合は消去に進まない。

   ```sh
   sudo gw0-install --check
   ```

4. **次のコマンドは確認後に対象 eMMC の全データを消去する。対象ディスクとバックアップを確認してから実行する。**

   ```sh
   sudo gw0-install
   ```

5. 完了後、表示された導入先の SSH ホスト鍵指紋を控え、/mnt/boot の EFI ファイルを確認する。電源を切り、USB を外して eMMC から起動する。有線は抜いたままにする。管理 PC で旧ホスト鍵を必要に応じて `ssh-keygen -R 192.168.1.7` で削除し、新しい指紋を照合して SSH 接続する。

失敗時は自動で再消去せず、ログと /mnt の状態を確認する。[ISO 導入の詳細・障害切り分け](docs/iso-build-notes.md) 参照。

## 3. 稼働中の gw0 の更新

`main` をシステム設計の正本、`gw0-local` を実機構成の正本とする。ISO から復元されるローカルコミットは network-local.nix、access-local.nix、boot-local.nix、hardware-configuration.nix を保持する。ローカルコミットは push しない。

作業前に作業ツリーが clean であること、既知良好な世代とローカル復旧手段があることを確認する。IP 変更はローカルコンソールから行う。

```sh
ssh user1@192.168.1.7
cd /etc/nixos
sudo git status -sb
```

### 未マージの feature ブランチを試す場合

境界制御の変更は原則として VM 試験を先行する。リモートブランチに直接切り替えず、gw0-local からローカル試験ブランチを作る。以下の feature ブランチ名と試験ブランチ名は例。

```sh
sudo git fetch origin
sudo git switch -c test-feature gw0-local
sudo git rebase origin/feat/example
sudo git diff --stat origin/feat/example HEAD
```

ローカル設定が残っていることを確認し、下記の「ビルド・適用」を行う。試験後は `sudo git switch gw0-local` で戻り、元の構成をビルド・再適用する。Git の切替だけでは稼働構成は戻らない。

### PR マージ後の main を取り込む場合

```sh
sudo git switch gw0-local
sudo git fetch --prune origin
sudo git rebase origin/main
sudo git branch --set-upstream-to=origin/main gw0-local
sudo git status -sb
sudo git diff --stat origin/main HEAD
```

実機固有設定のみが差分として残ることを確認する（初回導入直後は ahead 1、変更後は増え得る）。競合や取得エラー時は停止し、必要なら `sudo git rebase --abort` で中止する。

### ビルド・適用（共通）

```sh
sudo nixos-rebuild build --flake path:/etc/nixos#gw0
readlink -f /run/current-system
readlink -f result
nix store diff-closures /run/current-system ./result
```

差分を確認し、管理者が適用を承認した後に実行する。

```sh
sudo nixos-rebuild switch --flake path:/etc/nixos#gw0
systemctl --failed
ip -br addr
sudo nixos-rebuild list-generations
```

新規 SSH 接続と変更内容に応じた回帰試験を行う。path: 参照は Git 管理外ファイルも取り込み得るため、/etc/nixos に秘密情報を置かない。

IP・公開鍵だけを変更する場合や、SSH 不能時の復旧、ロールバックの詳細は [運用詳細](docs/operations.md) を参照。

## 4. ドキュメント

| ドキュメント | 内容 |
|---|---|
| [基本設計](docs/gateway-design.md) | gw0 の責務、ネットワーク契約、境界ポリシー |
| [ロードマップ](docs/roadmap.md) | M1〜M4 の計画と後続課題 |
| [ISO ビルド・起動](docs/iso-build-notes.md) | USB 作成、ISO 導入の詳細、障害切り分け・実測記録 |
| [運用詳細](docs/operations.md) | ローカル設定の変更、構成復旧、SSH 回帰試験、旧構成の移行 |
| [M1 実施記録](docs/m1-status.md) | SSH 管理経路と初期導入の受入記録 |
| [M2 設計・実施記録](docs/m2-plan.md) | 隔離境界・ルーティングの設計と実機受入 |
| [VM 試験](docs/vm-test.md) | 境界 VM 試験と設定リファクタリングの受入記録 |
