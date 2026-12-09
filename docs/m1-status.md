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

## 2026-12-09 オフライン導入実機試験（PR #12）

試験 ISO の revision: `6e71ea394a2f279bab65d739c073200e74102f9eba84cbb9b23dbd4cc17b8c4e`（feat/offline-install）。旧ネットワーク方式とは別の検証。

- [x] Compose による ISO ビルド、USB 起動、Live Wi-Fi 接続。
- [x] Live への複数管理 PC からの公開鍵 SSH 接続。
- [x] SHA-256 Git bundle の検証、非破壊 preflight 完走。
- [x] 対象 eMMC の消去確認、disko、ESP/root の作成とマウント。
- [x] Git 履歴・gw0-local・上流 origin/feat/offline-install・実機設定のコミット復元。
- [x] PSK 移行、ターゲット UID/GID と所有権の一致（996:994、ディレクトリ 0700、ファイル 0600）。
- [x] クロージャのローカル転送、nixos-install 完走。
- [x] systemd-boot、EFI フォールバック、Linux Boot Manager 登録・優先順位先頭。
- [x] 手動でターゲットに SSH ホスト鍵を生成し、指紋を事前取得。
- [x] USB 取り外し後の eMMC 起動、hostname gw0、Wi-Fi 自動接続、固定 IPv4、デフォルト経路。
- [x] 事前取得した ED25519 指紋との一致、SSH、sudo -n id。
- [x] zram 有効、IPv6 アドレスなし、有線 NIC DOWN。
- [ ] 最終変更後の ISO 再ビルド・再導入（ホスト鍵生成の自動化、初期ブランチ名明示）。
- [ ] DNS/HTTPS、forwarding、SSH 拒否条件、通常稼働環境での複数鍵の個別試験、Git 更新と nixos-rebuild。

### 実測値

| 項目 | 値 |
|---|---|
| NIC | wlan0 / enp3s0 |
| eMMC | /dev/mmcblk1, 29.1 GiB |
| root | ext4, 28 G 中 2.7 G 使用、24 G 空き（導入直後） |
| ESP | vfat, 1022 M 中 55 M 使用 |
| メモリ | 1.8 GiB 中 281 MiB 使用、1.5 GiB available（起動直後） |
| zram | 約 929 MiB、使用 0 B |
| EFI 変数 | 導入前 128 KiB 中 14 KiB 空き |

### 試験で得た知見

- Git リビジョンは SHA-1 (40 桁) と SHA-256 (64 桁) を許容し、検証用・ターゲット両方の git init で object-format を一致させる。SHA-256 の実機復元は成功。将来の remote fetch/rebase は別途検証。
- swap 一覧は `swapon --show=NAME --noheadings --raw` と表示モードを明示する。swap なしでも終了コード 0 を確認。
- Git の初期ブランチ名警告は非致命的。最終変更で初期ブランチを明示し、構造上の区切りを整理した。
- LoaderSystemToken の EFI 変数書き込みは Input/output error (ignoring)。boot entry 0003 の作成と起動は成功。原因は未確定であり、EFI 変数の自動削除や変更は追加しない。
- 初回起動前のターゲットにホスト鍵がなかったため、`ssh-keygen -A -f /mnt` で生成し ED25519 指紋を照合した。最終変更ではこの手順をインストーラーに追加。再導入での自動化検証は未実施。秘密鍵・PSK・実機の指紋そのものは記録しない。

M1 の中核は実証済み。PR #12 のマージを一区切りとし、残りの受入検証は別作業で継続する。

## 2026-12-09 継続構成管理の実機試験

- main の PR #12 マージ時点（dc8cbc1）からクリーンインストール成功（利用者報告）。個別のホスト鍵生成・初期ブランチ表示ログは未採取。
- eMMC が起動ごとに mmcblk0/mmcblk1 と変動する事象を確認。PR #13 で診断メッセージを改善。動的選択は未実装。
- [x] gw0-local の origin/main 追跡、SHA-256 Git の remote fetch。
- [x] コミッター情報の不足による rebase 失敗を repository-local user.name/user.email で解消。途中の rebase を abort して再実行し成功。
- [x] PR #13 のマージ（6722546）上へ実機固有コミットを rebase（0584af0）。差分は 3 ファイル、7 行、ahead 1、クリーン。
- [x] 通常の nixos-rebuild build は libgit2 の unknown object format 'sha256' で停止。path: を明示して回避。
- [x] nixos-rebuild build --flake path:.#gw0（49.040 秒）、switch（36.205 秒）。
- [x] 稼働中・ビルド結果・適用後のクロージャは同一（sysjffz17rlmig35apl6nsm5zwb1z6ag）。Generation 1 維持、systemd failed 0、wlan0 192.168.1.7/24、SSH 維持。
- [x] vmstat 観測中 swap 使用 0、最小 free 586280 KiB（約 573 MiB）、最大 wa 30%。既存クロージャ再利用時の評価・適用は実用的。
- [x] 新規クロージャ生成・世代追加・再起動後の確認・SSH 経由のロールバックと再適用（下記）。
- [ ] systemd-boot メニューからの旧世代起動による復旧。
- [ ] 新規パッケージの大規模導入やソースビルド時のリソース評価。
- [ ] コミッター情報のインストーラー自動設定後の再導入。git archive を利用した通常更新時のビルド方式。

path: は Git 管理外ファイルも取り込む可能性があるため秘密情報を /etc/nixos に置かない。更新・ロールバック手順は README を参照。

### 異なるシステム世代への更新・復旧試験（PR #16）

2026-12-09、main のコンソール案内追加後の構成で実機確認。

| 操作 | 結果 |
|---|---|
| switch | Generation 1 → 2。/etc/issue に gw0 の SSH・復旧案内を確認 |
| 再起動 | Generation 2 が Current、SSH 再接続成功、systemd failed 0 |
| 通常の switch --rollback | git+file:///etc/nixos の libgit2 SHA-256 非対応エラー |
| switch --flake path:/etc/nixos#gw0 --rollback | Generation 2 → 1、案内消失、systemd failed 0 |
| switch --flake path:.#gw0 | Generation 1 → 2、既存世代を再利用、案内復元 |

Generation 1 と 2 の NixOS version は 26.05.20261102.7dcdd87、kernel は 6.18.60。Generation 2 のクロージャは x4izrwdq28arzzav02a9qy4v3jbpk5fn-nixos-system-gw0-26.05.20261102.7dcdd87。Configuration Revision は両世代とも Unknown（path: 参照で Git リビジョンが自動取得されない可能性がある。追跡性改善は別途検討）。

ロールバックも明示的な path: 参照を標準とする。試験終了時は Generation 2 が Current、Generation 1 も保持。SSH 経由での更新・再起動・復旧・再適用は確認済み。ブートメニューからの旧世代起動、最終再適用後の systemd failed の再確認は未実施（最終ログに出力なし）。

## 残りの受入検証

### インストール直後

対象ディスクが eMMC であることを再確認してから破壊的操作を承認する。インストール成功後は USB を外し、有線は抜いたまま再起動する。

宅内管理端末:

```sh
ssh user1@192.168.1.7
```

再構築による SSH ホスト鍵変更は、インストーラーが表示する指紋または信頼できるローカルコンソールの指紋を確認してから信頼する。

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
sudo nixos-rebuild build --flake path:/etc/nixos#gw0
```

PR ブランチから導入した場合は、マージ済みであることを確認してから origin/main を取得し、gw0-local の上流を origin/main へ変更する。rebase の競合を解消してから rebuild する。管理者の承認の下で switch し、再起動後にも確認する。同一クロージャの fetch/rebase/build/switch と、異なる世代への更新・再起動・SSH 経由のロールバック・再適用は確認済み。ブートメニューによる復旧は残る。

## 技術的負債・確認待ち（機能変更は別 PR）

優先度高（M1 完了判定に関係）:

- 低メモリ・32GB eMMC 上での評価、ビルド、ESP 容量、GC と zram の実用性。
- 永続 wpa_supplicant の初回起動・自動接続は成功。再起動の繰り返し、生成設定・Nix Store・Git 履歴への PSK 非露出を検証する。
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
