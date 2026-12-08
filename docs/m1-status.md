# M1 — Bootstrap と SSH 管理経路

## 目的

Minimal ISO から初代 LIVA (32 GB eMMC, 2 GB RAM, 64-bit UEFI) に NixOS を導入し、宅内管理端末からのみ SSH 管理できる状態を確立する。M1 ではクラスタ接続・転送・NAT・DHCP 配信を行わない。

## 2026-12-06 時点の実機確認

- [x] テキストモード強制 Minimal ISO の起動（通常の ISO の GRUB メニューで停止する問題を回避）。
- [x] 有線 DHCP による Bootstrap 資材取得。
- [x] 無線・有線 NIC の検出、WPA2-PSK による接続。
- [x] 無線側 192.168.1.7/24、ホーム GW 192.168.1.1 への ping、ARP REACHABLE、外部 IPv4 1.1.1.3 への ping。
- [x] resolv.conf の 0600 を 0644 に変更した後、192.168.1.1 を DNS として名前解決成功。
- [x] PR #7 の修正後、cache.nixos.org からのダウンロード開始（ユーザー報告）。
- [ ] Flake 評価・disko 準備の正常終了。
- [ ] ディスク消去確認、disko、nixos-install の正常終了。
- [ ] USB を外し systemd-boot で起動。
- [ ] 再起動後の無線自動接続・固定 IPv4・DNS・HTTPS。
- [ ] SSH 管理経路と拒否条件、継続構成管理の検証。

ダウンロード開始はインストール完了を意味しない。root の初回 DNS 失敗の厳密な原因は未確定。PR #6 のキャッシュ再利用全分岐も未検証。

## 残りの受入検証

### インストール直後

対象ディスクが eMMC であることを再確認してから破壊的操作を承認する。インストール成功後は USB を外し、有線は抜いたまま再起動する。

宅内管理端末:

```sh
ssh user1@192.168.1.7
```

再構築による SSH ホスト鍵変更はローカルコンソールで指紋を確認してから信頼する。

gw0 上:

```sh
ip -br link
ip -br addr
ip -4 route
ip -6 addr
getent ahostsv4 cache.nixos.org
curl -4 --max-time 15 https://cache.nixos.org/nix-cache-info
sudo sysctl net.ipv4.ip_forward
sudo nft list ruleset
sudo sshd -T
sudo stat -c '%U %G %a %n' /var/lib/gateway-secrets /var/lib/gateway-secrets/wifi
df -h / /boot
free -h
swapon --show
```

期待値: 無線 192.168.1.7/24、GW/DNS 192.168.1.1、有線 DHCP/IP なし、IPv6 と forwarding 無効、SSH は無線側の宅内 IPv4 から管理者鍵のみ、PSK ファイル wpa_supplicant:wpa_supplicant 0600、親ディレクトリ 0700（オフライン方式）。ファイアウォール設定と実際のサービス動作の双方を確認する。

別鍵・パスワード・root SSH の拒否を確認。有線側拒否試験では隔離された試験リンクと一時的なテスト端末の経路を用い、宅内 LAN とのブリッジを作らない。拒否を単に経路不在と混同しない。秘密鍵・PSK をログやリポジトリへ出さない。

### 継続運用

```sh
cd /etc/nixos
sudo git status -sb
sudo git branch -vv
sudo git remote -v
sudo nixos-rebuild build --flake .#gw0
```

PR ブランチから導入した場合は、マージ済みであることを確認してから origin/main を取得し、gw0-local の上流を origin/main へ変更する。rebase の競合を解消してから rebuild する。管理者の承認の下で switch し、再起動後にも確認する。

## 技術的負債・確認待ち（機能変更は別 PR）

優先度高（M1 完了判定に関係）:

- 低メモリ・32GB eMMC 上での評価、ビルド、ESP 容量、GC と zram の実用性。
- 永続 wpa_supplicant サービスが専用ユーザー所有の Secrets を適切に扱い、再起動で接続できるか。生成設定・Nix Store・Git 履歴に PSK が露出しないこと。
- SSH の nftables ルールの評価と実際の拒否。転送無効を維持。
- ディスク候補の安全判定（マウント、swap、device mapper、live ISO の実体）。破壊的操作は実機と隔離テストで確認。
- 構文検証、固定入力による Nix 評価、ネットワーク/キャッシュ分岐の非破壊テストを CI 化する。

優先度中（再試行性・保守性）:

- キャッシュの同一/異なるブランチ、オフライン再利用、refresh 失敗、明示 checkout、同時実行時の検証。キャッシュと実行スクリプトのリビジョンが異なる場合の扱い。
- cleanup 後は Wi-Fi が切断される。有線 DHCP は自動復旧しないため、再取得時は復旧手順が必要。ディスク消去後の失敗は事前失敗と分けて扱う。
- 手動 wpa_supplicant 起動と NixOS 固有 runtime ディレクトリの依存。繰り返し問題が起きるなら標準サービス利用を再検討。
- IP/DNS 等の Bootstrap と永続設定の重複を整理し、設定ドリフトを防止。
- SSID 文字種制限は現状の明示的な制約。任意 SSID 対応は必要に応じて追加。
- install.sh のフェーズ境界を整理した後、関数抽出・テスト可能化を別コミットで検討する。

M1 の完了は受入検証後に判定し、未解決の安全上の問題は次工程へ持ち越さない。
