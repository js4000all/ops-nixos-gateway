# ops-nixos-gateway

宅内エージェントクラスタの独立したゲートウェイ gw0 の構成。M1 は SSH 管理経路の確立まで完了。ルーティングと Internet 向け送信元 NAT は M2 で実装する。宅内ルータにクラスタ LAN (10.10.0.0/24) 宛ての静的経路を設定する。DHCP/PXE は c0 が担当し、gw0 に DHCP/DNS サーバは搭載しない。M4 の隔離受入までクラスタを接続して運用しないこと。

現在の進捗・残項目: [M1 status](docs/m1-status.md)。後続計画: [Gateway roadmap](docs/roadmap.md)。目標設計: [gw0 基本設計](docs/gateway-design.md)。

## ISO ビルド（実験段階）

x86-64 Linux コンテナを実行できる Docker / Compose と Internet 接続、十分なディスク空き容量が必要。ホストへの Nix 導入は不要。

    make iso

Makefile は Docker Compose のショートカット。GNU Make がない場合は従来どおり `docker compose run --rm build` でも実行できる。`make help` で他のターゲットを確認できる。

`dist/gw-installer.iso` と `dist/gw-installer.iso.sha256` を生成する。Nix Store は named volume に保持する。ビルド対象は checkout の HEAD（未コミット変更は対象外）で、既存の flake.lock を使用する。

実機向けの非秘密設定は下記の .env と authorized_keys で指定する。IP アドレスの既定値は従来の gw0 構成。SSID は ASCII 英数字、空白、ドット、アンダースコア、ハイフンに限定する。PSK は渡さない。ハードウェア構成は初代 LIVA の実測に基づく gateway/hardware/liva.nix を使用する。初代 LIVA で eMMC 起動を確認済み。

ISO に gw0 の system closure と disko を含め、/etc/gw0-system に生成済みシステムのパスを記録する。ビルド済み disko スクリプト、Git bundle、実機設定も内包する。導入は gw0-install に一本化する。旧ネットワーク方式の install.sh は LIVA で完走未確認のため廃止した。

コンテナ内 Nix sandbox は無効化しているため、信頼できる checkout のみビルドすること。Docker イメージはバージョンタグ固定（digest 固定は未実施）。

### デプロイ設定

`.env.example` を `.env` にコピーし、実機に合わせて設定する。IP アドレスは IPv4 のみ、プレフィックス長は 1–30。上流ルータは宅内 LAN 内の別の有効なホストでなければならず、両 LAN の重複・ネットワーク/ブロードキャストアドレスの使用を拒否する。CIDR とクラスタ側送信元許容範囲は Nix で導出する。

| 環境変数 | 既定値 |
|---|---|
| GW0_UPLINK_ADDRESS | 192.168.1.7 |
| GW0_UPLINK_PREFIX_LENGTH | 24 |
| GW0_UPLINK_GATEWAY | 192.168.1.1 |
| GW0_NAMESERVERS | 上流ルータの IPv4（複数は空白区切り） |
| GW0_DOWNLINK_ADDRESS | 10.10.0.1 |
| GW0_DOWNLINK_PREFIX_LENGTH | 24 |

複数 DNS の例: `GW0_NAMESERVERS="192.168.1.1 1.1.1.1"`。クラスタ LAN の既定値は標準構成。変更時は c0 や他のクラスタ端末、宅内ルータの静的経路も整合させる。以後の手順中の IP アドレスは既定値の例であり、変更した場合は実際の値に読み替える。

ビルド環境のリポジトリ直下に Git 管理外の `authorized_keys` を作り、管理端末の **公開鍵（.pub）だけ**を1行1鍵で記載する。現在の入力形式は raw ssh-ed25519 公開鍵（鍵オプションなし）。空行、コメント、末尾の鍵コメントは無視し、鍵本体だけを生成した access-local.nix に記録する。実際の管理者鍵は main には置かない。公開鍵が欠落・空・不正な場合はビルドを停止する。鍵なしで ISO の生成だけを試す場合は `GW0_ALLOW_EMPTY_KEYS=1` を明示する（鍵なし ISO は gw0-install が消去前に拒否する）。

`.env` と `authorized_keys` はローカル入力で、コミットしない。秘密鍵・PSK は指定しない。従来の公開鍵は Git 履歴には残るため、旧コミットの履歴を含む ISO の Git bundle からも参照できるが、新構成では認可に使用しない（履歴書き換えはしない）。

### Live 環境の Wi-Fi / SSH 検証

`.env.example` を `.env` にコピーし、実機の GW0_UPLINK、GW0_DOWNLINK、GW0_SSID、GW0_DISK を指定して ISO を生成する。上記の公開鍵ファイルも用意する。これらは Git 管理外でも ISO/Nix Store に含まれるため、秘密情報を指定しない。Live と導入先の SSH は同じローカル公開鍵リストを使用する。

有線を抜き、192.168.1.7 が他の端末で使用されていないことを確認して USB 起動する。Live コンソールで次を実行する。

    sudo gw0-wifi

WPA2 パスフレーズは非表示で入力する。導出した PSK は Live の /run/gw0-secrets/wifi にのみ保存し、再起動で消える。親ディレクトリは 0700、ファイルは 0600 とし、いずれも wpa_supplicant:wpa_supplicant 所有とする。接続失敗時は再実行する。管理 PC から:

    ssh user1@192.168.1.7

初回接続時は Live コンソールで `sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` を実行し、指紋を照合する。Live のホスト鍵は再起動で変わり得る。SSH パスワード認証・root ログインは禁止し、Wi-Fi 側の宅内 IPv4 からのみ SSH を許可する。内蔵ディスクへの書き込みは行わない。

疎通確認: `ip -br addr`、`ip -4 route`、`sudo wpa_cli -i <無線NIC> status`、`sudo nft list ruleset`、`sudo systemctl status sshd wpa_supplicant-<無線NIC>`。通常稼働用 gw0 の構成は変更しない。

2026-12-08 の実機検証では、手動で秘密ファイルの所有者を変更し、サービスに BindReadOnlyPaths=/run/gw0-secrets を追加した状態で Wi-Fi 認証、192.168.1.7/24、無線経由のデフォルト経路、user1 の SSH 接続と sudo -n id の成功を確認した。NixOS 26.05 の wpa_supplicant は専用ユーザーと RootDirectory によるサンドボックスを使用し、secretsFile 自体の bind mount は標準モジュールが生成している。今回の修正では所有権を設定し、userControlled を有効化するが一般ユーザーへの wpa_supplicant グループ付与は行わない。修正版 ISO で手動の chown、ディレクトリ作成、systemd override なしに sudo gw0-wifi から Wi-Fi 接続と user1 の SSH 接続まで成功した。SSH 経由の wpa_cli でも WPA2-PSK、wpa_state=COMPLETED、192.168.1.7 を確認済み。追加 bind mount は不要だった。

接続待機中の初回 wpa_cli が制御ソケット未準備のためエラーを表示したが、その後接続確認に成功した。待機中の stderr を抑制し、待機メッセージとタイムアウト時の診断案内を追加した。また、標準の getty ヘルプを gw0 専用の Wi-Fi / SSH 案内に変更した。後続のオフライン導入試験で Live 起動と複数の管理 PC からの SSH 接続を確認した。表示内容の個別確認と SSH 拒否条件（別鍵、パスワード、root、有線側）は未検証。

通常稼働用の /var/lib/gateway-secrets/wifi は既存インストーラーでは root 所有となるため、オフライン導入ではターゲットのユーザー DB に基づく所有権設定と tmpfiles によって専用サービスユーザーの読み取り権限を確保する。

### ビルド・USB 起動時の注意

- ビルドスクリプトは `git archive HEAD` を使用する。ローカルで設定を変更した場合はコミットしてから再ビルドすること（push は不要）。未コミット変更は警告なしに除外される。
- 初代 LIVA では GRUB のグラフィカルメニューで停止する事象があるため、`installer/iso.nix` の `isoImage.forceTextMode = true;` を維持する。`nomodeset` と `systemd.unit=multi-user.target` はカーネル以降の設定であり、GRUB の表示モードとは別である。
- USB への書き込みは DD（raw image）方式とする。Rufus 等の ISO 展開方式は使用しない。実際に FAT32 のラベル `NIXOS-MINIM` が生成され、initrd が期待する ISO9660 のラベルと一致せず、`/sysroot/iso` のマウント待ちでタイムアウトした。DD 方式での再試行後、Live 起動に成功した。

詳細な書き込み手順、障害切り分け、実測値、残項目は [ISO build and boot notes](docs/iso-build-notes.md) を参照。

## オフライン導入（実験段階）

初代 LIVA の実測値は GW0_UPLINK=wlan0、GW0_DOWNLINK=enp3s0、GW0_DISK=/dev/mmcblk1。実機に合わせ .env を設定し、SSID も指定する。ビルドは名前付き Git ブランチのコミット済み HEAD を使用する（完全な Git 履歴が必要）。秘密情報をコミットしないこと。ISO に履歴と生成した非秘密設定が含まれる。

USB 起動後、コンソールで sudo gw0-wifi を実行し、管理 PC から SSH 接続する。まず非破壊検査を実施する。

    sudo gw0-install --check

**警告: 次のコマンドは確認後に対象 eMMC の全データを消去する。バックアップと対象デバイスの確認が必須。**

    sudo gw0-install

disko の事前生成スクリプトで GPT / ESP 1 GiB / ext4 root を構成する。Live の PSK をターゲットにコピーし、ターゲットのユーザー DB で所有権を設定する。クロージャをローカルストアへ転送後、nixos-install --system で導入する。ネットワークからのパッケージ取得や flake 評価は不要な設計。/etc/nixos には Git bundle と生成済み構成から gw0-local ブランチを復元する。試験ブランチから導入した場合はマージ後に origin/main を上流に変更する。

インストーラーはターゲット内で SSH ホスト鍵を生成し、ED25519 公開鍵の指紋を表示する（実機で成功した手動手順を自動化。main からのクリーンインストールも成功、個別ログは未採取）。完了後は /mnt/boot の EFI ファイルを確認し、表示された指紋を控え、電源を切って USB を外し再起動する。管理 PC で旧 Live ホスト鍵の登録を必要に応じて ssh-keygen -R 192.168.1.7 で削除し、新しい指紋を照合して接続する。失敗時は自動で再消去しない。/mnt とログを確認し、必要に応じ USB から再起動する。

EFI 変数領域は実測 128 KiB 中空き 14 KiB。既存 Debian の Boot0000 / Boot0001 は旧 ESP を参照する。EFI 変数の自動削除は行わない。2026-12-09 の実機試験では LoaderSystemToken 書き込み時に I/O error（ignoring）が出たが、Linux Boot Manager の登録・優先順位変更・eMMC 起動に成功した。原因は未確定。詳細は [M1 status](docs/m1-status.md) を参照。

## 通常運用

main をシステム設計の正本とし、gw0-local を実機構成の正本とする。初回導入時のローカルコミットには network-local.nix、access-local.nix、boot-local.nix、hardware-configuration.nix を含む。以後は変更をローカルコミットとして追加する。push はローカル設定で抑止する。テストブランチから導入した場合は、マージ後に origin/main を上流に設定し直す。

    ssh user1@192.168.1.7
    cd /etc/nixos
    sudo git status -sb

作業ツリーがクリーンで、上流が origin/main であることを確認する。既存導入環境でコミッター情報が未設定なら、リポジトリ内だけに設定する。

    sudo git config --local user.name 'NixOS Local'
    sudo git config --local user.email 'nixos-local@localhost'

    sudo git pull --rebase
    sudo git status -sb
    sudo git diff --stat origin/main HEAD

競合や取得エラー時は停止し、解消または git rebase --abort を行う。実機固有設定の差分が意図どおりであることを確認する。

未マージ PR の実機試験では、リモートブランチへ直接切り替えない（実機固有設定が欠落する）。gw0-local から新しいローカル試験ブランチを作り、試験対象へ rebase する。作業ツリーが clean であることを確認してから実施する。例:

    sudo git fetch origin
    sudo git switch -c test-m2-pr23 gw0-local
    sudo git rebase origin/feat/m2-closed-forward-boundary
    sudo git log --oneline origin/feat/m2-closed-forward-boundary..HEAD
    sudo git diff --stat origin/feat/m2-closed-forward-boundary HEAD
    sudo nixos-rebuild build --flake path:/etc/nixos#gw0

試験ブランチはローカル専用とし、push しない。合格して PR が main にマージされた後は gw0-local を origin/main へ rebase し、実機固有設定が維持されることを確認する。今後の境界制御の変更は原則として [VM 試験](docs/vm-test.md) を先行する。


### M2 第2工程の既存 gw0 からの移行（再インストール不要）

本変更より前の構成で稼働している gw0 は、**rebase の前に**現在の管理者鍵をローカル設定へ移す。既知良好な世代と復旧 USB を確保し、/etc/nixos が clean であることを確認する。既存 gateway/configuration.nix の user1 の authorizedKeys.keys リストをそのままコピーして access-local.nix を作る。

```nix
{ ... }: {
  users.users.user1.openssh.authorizedKeys.keys = [
    # ここに既存の実際の公開鍵の文字列をコピー（秘密鍵は不可）
  ];
}
```

空のまま適用しない。network-local.nix には従来の実測値（下記）を既存 myHost の属性に追記する。

```nix
  myHost.uplinkAddress = "192.168.1.7";
  myHost.uplinkPrefixLength = 24;
  myHost.uplinkGateway = "192.168.1.1";
  myHost.nameservers = [ "192.168.1.1" ];
  myHost.downlinkAddress = "10.10.0.1";
  myHost.downlinkPrefixLength = 24;
```

```sh
cd /etc/nixos
sudo git add -f network-local.nix access-local.nix
sudo git commit -m 'local: preserve network and administrator keys'
sudo git status -sb
```

ここで新モジュール導入前の HEAD を再評価しない。旧 main は追加した IP オプションをまだ知らない。試験ブランチを作成して対象 PR に rebase するか、マージ後に gw0-local を origin/main へ rebase してからビルドする。既存の NIC、SSID、ディスクの設定と鍵リストを維持し、下記のビルド・差分確認を実施する。適用時は既存世代を保持し、別の新規 SSH 接続で全管理者鍵、拒否条件、IP/経路、nftables 境界を再確認する。

### 稼働中の環境設定・管理者鍵の変更

network-local.nix / access-local.nix を編集し、変更ファイルをローカルコミットに追加する。push はしない。変更内容を確認してから下記の build/switch 手順を実施する。IP の変更はローカルコンソールから行い、鍵の変更は既存 SSH セッションを保持しつつ新規接続を検証する。新しい鍵の追加を確認後に古い鍵を削除する。

復元用 ISO の再生成時はビルド環境の .env / authorized_keys に最新値を手動反映する。ローカルブランチのバックアップは必要に応じて用意する（例: git bundle）。同期機構・バックアップの自動化は対象外。鍵の失効時は旧 ISO と旧 NixOS 世代に認可情報が残る点に注意する。古い鍵を持つ端末が利用できる旧環境を起動しない。

### ビルド・適用

2026-12-09 の実機検証では SHA-256 Git リポジトリの fetch/rebase は成功したが、通常の Flake 参照は Nix 内部の libgit2 が SHA-256 に対応せず失敗した。明示的な path: 参照では build/switch とも成功した。

    sudo nixos-rebuild build --flake path:/etc/nixos#gw0
    readlink -f /run/current-system
    readlink -f result
    nix store diff-closures /run/current-system ./result

ビルド結果を確認し、管理者が適用を承認した後に実行する。

    sudo nixos-rebuild switch --flake path:/etc/nixos#gw0
    systemctl --failed
    ip -br addr
    sudo nix-env --list-generations -p /nix/var/nix/profiles/system

path: は Git の追跡対象による絞り込みを行わない。未追跡・無視対象のファイルや Git メタデータも取り込まれ得るため、/etc/nixos に秘密情報を置かず、ビルド前に不要なファイルがないことを確認する。PSK は /var/lib/gateway-secrets に保持し、管理者秘密鍵はクラスタへ置かない。コミット済みファイルのみを git archive HEAD で一時ディレクトリへ展開する方式は今後の改善候補（実機未検証）。

### ロールバック

異なるシステム世代への更新後に問題が起きた場合、SSH またはローカルコンソールから次を実行する。

    sudo nixos-rebuild switch --flake path:/etc/nixos#gw0 --rollback
    nixos-rebuild list-generations
    systemctl --failed

通常の --rollback でも Nix が Flake を Git リポジトリとして読み込もうとするため、実機では libgit2 の SHA-256 非対応エラーとなった。ロールバックにも path: を明示する。

SSH が利用できない場合は systemd-boot から旧世代を選択する。旧世代が存在することを事前に確認し、検証完了前に GC で削除しない。システムのロールバックは Git の HEAD や永続データを巻き戻さない。構成を修正するまで新しい構成を再適用しない。2026-12-09 に Generation 1 → 2、再起動・SSH 再接続、2 → 1 のロールバック、最新版の再適用（2 の再利用）を確認済み。復旧後の最新版再適用には上記の switch を使用する。ブートメニューからの旧世代起動は未検証。ネットワーク変更はローカルコンソールから行う。

### SSH forwarding の無効化

通常稼働用 gw0 は PR #20 で SSH forwarding を無効化した。2026-12-09 に新規 SSH/sudo、remote/direct TCP forwarding 拒否、再起動後の SSH 再接続と設定維持を実機確認済み。

管理 PC から（新規接続を使用）:

    ssh -o ControlMaster=no -o ControlPath=none user1@192.168.1.7 'sudo -n id'
    ssh -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes -N -R 127.0.0.1:18080:127.0.0.1:22 user1@192.168.1.7
    ssh -o ControlMaster=no -o ControlPath=none -W 127.0.0.1:22 user1@192.168.1.7

期待結果は順に uid=0、remote port forwarding failed、administratively prohibited。gw0 上で以下を確認する。

    sudo sshd -T | grep -Ei '^(DisableForwarding|AllowTcpForwarding|AllowAgentForwarding|AllowStreamLocalForwarding|X11Forwarding|PermitTunnel) '

DisableForwarding は yes、他5項目は no。再起動後も新規 SSH 接続と実効設定を確認する。agent/stream-local/X11/tunnel の個別通信拒否試験は未実施。詳細は [M1 status](docs/m1-status.md) を参照。

## 受入検証（M1 完了・再検証用）

- ディスク候補、NIC 検出、誤認証時に消去前に停止することを確認。
- 無線のみでインストール、USB を外して再起動。
- IP が 192.168.1.7/24、デフォルト経路と DNS が 192.168.1.1 であること。
- 管理者鍵で SSH と sudo が成功し、別の鍵・パスワード・root ログインが失敗すること。
- 隔離した有線テストネットワークから SSH が拒否されること（必要に応じテスト端末に静的経路を設定）。
- nft list ruleset、sysctl net.ipv4.ip_forward、ip -6 addr、ip addr で SSH 制限、転送無効、IPv6 無効、有線未設定を確認。
- Secrets ファイルの所有者・0600、Git 管理対象外、生成された設定に PSK が直接含まれないことを確認。値自体をログに出さない。
- git pull と nixos-rebuild build/switch を確認。
- 失敗時はコンソールからロールバックまたは再構築。

依存は ops-nixos-provisioner の lock を初期値としてコピーした独立構成。ディスク定義と Bootstrap の設計を同リポジトリから流用。2026-12-09、M1 完了。オフライン導入・eMMC 起動・SSH 管理、DNS/HTTPS、転送・IPv6 無効、nftables の実効設定、SSH 認証の拒否条件、秘密ファイルの権限と Git HEAD への実 PSK 非露出、Git による構成更新と SSH 経由のロールバックを実機確認済み。有線側 SSH 拒否の実パケット試験は M2 に引き継ぎ、成功するまでクラスタを接続しない。Git 全履歴・Nix Store 全体の秘密情報検証、ブートメニューからの復旧などは未検証。詳細な完了記録・引継ぎ事項は [M1 status](docs/m1-status.md) を参照。
