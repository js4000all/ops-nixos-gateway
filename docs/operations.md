# gw0 運用詳細

日常的な更新は [README](../README.md) を参照。本書ではローカル構成の管理、復旧、回帰試験、旧構成からの移行を扱う。以下の IPv4 は標準構成の例で、変更した環境では読み替える。

## ローカルブランチの管理

ISO 導入時に実機固有の4ファイルを一つのローカルコミットに格納し、以後は変更の都度コミットを追加する。main はシステム設計の正本、gw0-local は実機固有設定の正本。push はインストーラーのローカル設定（push.default と origin の pushurl）で抑止する。

コミッター情報が未設定の場合は、リポジトリ内に限って設定する。

```sh
cd /etc/nixos
sudo git config --local user.name 'NixOS Local'
sudo git config --local user.email 'nixos-local@localhost'
```

すでに上流が origin/main である場合は `sudo git pull --rebase` でも更新できる。試験用のローカルブランチは push しない。feature の一時試験は [README](../README.md) の test 手順に従い、終了後は gw0-local と試験前の稼働構成の双方を復元する。Git のブランチ切替と NixOS の適用は別の操作である。

## 稼働中の環境設定・管理者鍵の変更

network-local.nix / access-local.nix を編集し、変更ファイルをローカルコミットに追加する。push はしない。変更内容を確認してから [README の build/switch 手順](../README.md) を実施する。IP の変更はローカルコンソールから行い、鍵の変更は既存 SSH セッションを保持しつつ新規接続を検証する。新しい鍵の追加を確認後に古い鍵を削除する。

復元用 ISO の再生成時はビルド環境の .env / authorized_keys に最新値を手動反映する。ローカルブランチのバックアップは必要に応じて用意する（例: git bundle）。同期機構・バックアップの自動化は対象外。鍵の失効時は旧 ISO と旧 NixOS 世代に認可情報が残る点に注意する。古い鍵を持つ端末が利用できる旧環境を起動しない。

## ビルド・適用

2026-12-09 の実機検証では SHA-256 Git リポジトリの fetch/rebase は成功したが、通常の Flake 参照は Nix 内部の libgit2 が SHA-256 に対応せず失敗した。明示的な path: 参照では build/switch とも成功した。

実際の build・差分確認、feature の一時試験（test）と main の恒久適用（switch）は [README](../README.md) の手順に従う。システムプロファイルの世代確認には `sudo nix-env --list-generations -p /nix/var/nix/profiles/system` も使用できる。

path: は Git の追跡対象による絞り込みを行わない。未追跡・無視対象のファイルや Git メタデータも取り込まれ得るため、/etc/nixos に秘密情報を置かず、ビルド前に不要なファイルがないことを確認する。PSK は /var/lib/gateway-secrets に保持し、管理者秘密鍵はクラスタへ置かない。コミット済みファイルのみを git archive HEAD で一時ディレクトリへ展開する方式は今後の改善候補（実機未検証）。

## ロールバック

### test による一時適用からの復帰

`nixos-rebuild test` は起動時の既定構成を変更せずに稼働中の構成だけを切り替える（[NixOS マニュアル](https://nixos.org/manual/nixos/stable/#sec-changing-config)）。試験前のシステムプロファイルが維持されるため、既定の既知良好な世代に再起動するか、gw0-local を再度 test して復帰する。試験後は Git ブランチ・世代・システムパスとサービスを確認する。test のために `switch --rollback` を実行してはならない。

test は VM のような隔離環境ではない。ネットワーク・サービスの状態を実際に変更し、永続データやアプリケーションの状態変更は再起動・ロールバックだけでは元に戻らない。破壊的・不可逆な変更は実機で一時試験せず、VM とバックアップ・復旧手順を先行する。実機でのこの一時試験・復帰手順全体は新たに文書化したもので、実機受入済みとは扱わない。

### switch による恒久適用からの復旧

異なるシステム世代への更新後に問題が起きた場合、SSH またはローカルコンソールから次を実行する。

    sudo nixos-rebuild switch --flake path:/etc/nixos#gw0 --rollback
    nixos-rebuild list-generations
    systemctl --failed

通常の --rollback でも Nix が Flake を Git リポジトリとして読み込もうとするため、実機では libgit2 の SHA-256 非対応エラーとなった。ロールバックにも path: を明示する。

SSH が利用できない場合は systemd-boot から旧世代を選択する。旧世代が存在することを事前に確認し、検証完了前に GC で削除しない。システムのロールバックは Git の HEAD や永続データを巻き戻さない。構成を修正するまで新しい構成を再適用しない。2026-12-09 に Generation 1 → 2、再起動・SSH 再接続、2 → 1 のロールバック、最新版の再適用（2 の再利用）を確認済み。復旧後の最新版再適用には [README](../README.md) の恒久適用（switch）手順を使用する。ブートメニューからの旧世代起動は未検証。ネットワーク変更はローカルコンソールから行う。

## SSH 管理経路の回帰試験

通常稼働用 gw0 は PR #20 で SSH forwarding を無効化した。2026-12-09 に新規 SSH/sudo、remote/direct TCP forwarding 拒否、再起動後の SSH 再接続と設定維持を実機確認済み。

管理 PC から（新規接続を使用）:

    ssh -o ControlMaster=no -o ControlPath=none user1@192.168.1.7 'sudo -n id'
    ssh -o ControlMaster=no -o ControlPath=none -o ExitOnForwardFailure=yes -N -R 127.0.0.1:18080:127.0.0.1:22 user1@192.168.1.7
    ssh -o ControlMaster=no -o ControlPath=none -W 127.0.0.1:22 user1@192.168.1.7

期待結果は順に uid=0、remote port forwarding failed、administratively prohibited。gw0 上で以下を確認する。

    sudo sshd -T | grep -Ei '^(DisableForwarding|AllowTcpForwarding|AllowAgentForwarding|AllowStreamLocalForwarding|X11Forwarding|PermitTunnel) '

DisableForwarding は yes、他5項目は no。再起動後も新規 SSH 接続と実効設定を確認する。agent/stream-local/X11/tunnel の個別通信拒否試験は未実施。詳細は [M1 status](m1-status.md) を参照。

## 再導入・変更後の確認

`ip -br addr`、`ip -4 route`、`cat /etc/resolv.conf`、`sysctl net.ipv4.ip_forward`、`sudo nft list ruleset`、`systemctl --failed`、`sudo sshd -T` を記録し、対象工程の期待値と比較する。M1 時点の期待値（転送無効・有線 IP なし）を M2 以降の実装にそのまま適用しない。[M1 受入手順](m1-status.md)、[M2 受入条件](m2-plan.md)、[VM 試験](vm-test.md) を参照。

## M2 第2工程の既存 gw0 からの移行（再インストール不要）

PR #25 より前の構成で稼働している gw0 は、**rebase の前に**現在の管理者鍵をローカル設定へ移す。既知良好な世代と復旧 USB を確保し、/etc/nixos が clean であることを確認する。既存 gateway/configuration.nix の user1 の authorizedKeys.keys リストをそのままコピーして access-local.nix を作る。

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

ここで新モジュール導入前の HEAD を再評価しない。旧 main は追加した IP オプションをまだ知らない。試験ブランチを作成して対象 PR に rebase するか、マージ後に gw0-local を origin/main へ rebase してからビルドする。既存の NIC、SSID、ディスクの設定と鍵リストを維持し、[README のビルド・差分確認](../README.md) を実施する。適用時は既存世代を保持し、別の新規 SSH 接続で全管理者鍵、拒否条件、IP/経路、nftables 境界を再確認する。

既存環境の再インストール不要の移行手順として用意したもの。2026-12-23 の PR #25 受入では旧環境の維持が不要だったためクリーンインストールを選択し、上記のインプレース移行は未実施。
