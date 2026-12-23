# M1 — Bootstrap と SSH 管理経路

## 目的

Minimal ISO から初代 LIVA (32 GB eMMC, 2 GB RAM, 64-bit UEFI) に NixOS を導入し、宅内管理端末からのみ SSH 管理できる状態を確立する。M1 ではクラスタ接続・転送・NAT・DHCP 配信を行わない。

## 完了判定（2026-12-09）

M1 は完了。運用者の承認に基づき、オフライン導入、宅内 Wi-Fi 経由の SSH 管理、GitHub を正本とする継続構成管理、世代切り替え・復旧を受入済みとする。クラスタ向けゲートウェイとしての運用開始を意味しない。有線側の実パケットによる SSH 拒否試験は M2 の隔離試験へ引き継ぎ、成功するまでクラスタを接続しない。M4 の総合隔離受入も維持する。

### 最終受入結果

| 項目 | 実機結果 |
|---|---|
| 導入・起動 | main からのクリーンインストール成功、eMMC 起動、Wi-Fi 自動接続 |
| IPv4 | wlan0 192.168.1.7/24、default via 192.168.1.1、enp3s0 DOWN・IP なし |
| DNS・HTTPS | resolv.conf の nameserver 192.168.1.1、getent ahostsv4 cache.nixos.org 成功、HTTPS nix-cache-info 取得成功 |
| 転送・IPv6 | net.ipv4.ip_forward=0、net.ipv6.conf.all.disable_ipv6=1、IPv6 アドレスなし |
| nftables | input policy drop、temp-ports 空、rpfilter 有効、wlan0・宅内 IPv4・宛先 192.168.1.7 の TCP/22 を明示許可 |
| 待受 | ss -lntup で sshd の 0.0.0.0:22 のみ観測 |
| sshd -T | AddressFamily inet、PermitRootLogin no、PubkeyAuthentication yes、PasswordAuthentication no、KbdInteractiveAuthentication no、AllowUsers user1、AuthenticationMethods publickey |
| SSH 正試験 | 管理者鍵による SSH と sudo 成功、ホスト鍵指紋照合成功 |
| SSH 負試験 | 公開鍵なし（password/keyboard-interactive 指定）、root、nobody、未登録 ED25519 鍵を拒否。c0 でホスト鍵照合後、IdentityAgent=none、IdentitiesOnly=yes、StrictHostKeyChecking=yes の一時鍵試験で Permission denied (publickey) |
| 秘密情報 | /var/lib/gateway-secrets は wpa_supplicant:wpa_supplicant 0700、wifi は同所有者 0600。実 PSK を標準入力経由で git grep -q -F -f - HEAD に渡し、終了コード 1（該当なし）を確認。値は記録しない |
| 継続運用 | SHA-256 Git fetch/rebase、path: build/switch、Generation 1 → 2 → 再起動 → 1 → 2、SSH 維持・再接続 |
| 最終稼働確認 | systemctl --failed 0 件、Git status は gw0-local が origin/main に ahead 1、クリーン |

sshd -T は設定名の大文字小文字を区別しない grep で絞り込むこと（今回の出力は CamelCase）。M1 完了時点では SSH の TCP/agent/stream-local forwarding は許可状態だった。その後 PR #20 で無効化し、下記の追加受入試験を実施した。カーネルの IP forwarding とは別の機能である。拒否試験はクライアントのホスト鍵検証エラーと認証拒否を区別した。

### 引継ぎ事項

| 項目 | 時期・完了条件 |
|---|---|
| 有線側 SSH 拒否 | M2 必須ゲート。隔離した試験端末を使用し、gw0 の input までパケットが到達する条件で TCP/22 拒否を確認する。経路不在のみを成功としない。Wi-Fi 側 SSH 許可の回帰試験も行う。クラスタ接続前に完了 |
| 隔離・転送・NAT | M2/M4。input と forward を分離し、宅内への新規接続拒否、送信元詐称、再起動時の fail-open 防止、外部通信遮断を実運用構成で確認。M4 総合試験まで c0 を移設しない |
| SSH forwarding | 解消済み（2026-12-09、PR #20）。全6設定の無効化、TCP remote/direct 拒否、新規 SSH/sudo、再起動後の SSH と設定維持を確認。その他方式の個別通信試験は未実施。M2 の管理経路回帰試験は維持 |
| PSK 非露出 | HEAD の実値照合済み。Git 全履歴・生成設定・Nix Store 全体は未検証。次の秘密管理変更・クラスタ接続前に対象範囲を確認し、値を出力しない |
| 管理者鍵 | Live で両管理 PC の接続成功。通常稼働で両鍵を個別に指定した正試験は未確認。管理経路変更前に確認 |
| 復旧 | SSH rollback は実証済み。systemd-boot メニューからの旧世代起動は未検証。ネットワーク変更前にローカル復旧手段を確保する |
| インストーラー | PR #13 の診断表示、PR #14 のコミッター情報自動設定後の再導入は未検証。次回 ISO 構築・再導入時に確認。eMMC 番号変動への永続識別子対応は別課題 |
| リソース・保守 | 大規模追加ビルド、GC・ESP 容量、CI、Git archive による更新スナップショット、Configuration Revision の追跡性改善は必要に応じ実施 |

完了は上記の実測範囲に限定する。未検証項目を合格扱いしない。gw0 は引き続き人間が独立管理し、エージェントに管理権限・認証情報・変更権限を付与しない。

## 2026-12-09 SSH forwarding 無効化の追加受入（PR #20）

M1 完了後の引継ぎ事項を解消するため、通常稼働用 gw0 の SSH forwarding を無効化した。運用者が提供した実機ログと受入承認に基づく記録。M1 の当初の実測結果は履歴として維持する。

| 試験 | 実測結果 |
|---|---|
| 実効設定 (`sudo sshd -T`) | DisableForwarding yes、AllowTcpForwarding no、AllowAgentForwarding no、AllowStreamLocalForwarding no、X11Forwarding no、PermitTunnel no |
| 認証ポリシー | AddressFamily inet、PermitRootLogin no、PubkeyAuthentication yes、PasswordAuthentication no、KbdInteractiveAuthentication no、AllowUsers user1、AuthenticationMethods publickey |
| 新規 SSH と sudo | ControlMaster=no、ControlPath=none で接続し sudo -n id が uid=0(root) を返した |
| Remote TCP forwarding | ExitOnForwardFailure=yes、-R 127.0.0.1:18080:127.0.0.1:22 で Error: remote port forwarding failed for listen port 18080 |
| Direct TCP forwarding | -W 127.0.0.1:22 で channel 0: open failed: administratively prohibited: open failed / stdio forwarding failed |
| 再起動 | 2026-12-09 12:13:46 UTC に sudo reboot、SSH 切断後に ssh gw0 で再接続成功 |
| 再起動後 | sshd -T で上記6設定の無効化を再確認 |

管理経路を維持したまま TCP forwarding の拒否を実証し、設定の永続性も確認した。運用者承認により SSH forwarding の引継ぎ事項は解消済みとする。agent、stream-local、X11、tunnel の個別通信拒否試験、再起動後の TCP forwarding 拒否再試験は未実施であり、実測済みとは扱わない。有線側 SSH 拒否、M2 の回帰試験、M4 の総合隔離受入は引き続き必須。クラスタ接続の承認を意味しない。

## 2026-12-06 時点の実機確認（履歴）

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

path: は Git 管理外ファイルも取り込む可能性があるため秘密情報を /etc/nixos に置かない。更新は [README](../README.md)、ロールバックは [運用詳細](operations.md#ロールバック) を参照。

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

ロールバックも明示的な path: 参照を標準とする。試験終了時は Generation 2 が Current、Generation 1 も保持。SSH 経由での更新・再起動・復旧・再適用は確認済み。ブートメニューからの旧世代起動は未検証。最終再適用後の systemd failed は後続の最終受入試験で 0 件を確認。

## 再検証用手順（構成変更・再導入時）

以下は M1 当時の再検証手順。M2 以降のネットワークや転送の期待値には [M2 受入条件](m2-plan.md) を使用する。SSH 回帰試験のコマンドは [運用詳細](operations.md#ssh-管理経路の回帰試験) に記載。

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

### M1 当時の総合受入チェックリスト（履歴）

- ディスク候補、NIC 検出、誤認証時に消去前に停止することを確認。
- 無線のみでインストール、USB を外して再起動。
- IP が 192.168.1.7/24、デフォルト経路と DNS が 192.168.1.1 であること。
- 管理者鍵で SSH と sudo が成功し、別の鍵・パスワード・root ログインが失敗すること。
- 隔離した有線テストネットワークから SSH が拒否されること（必要に応じテスト端末に静的経路を設定）。
- nft list ruleset、sysctl net.ipv4.ip_forward、ip -6 addr、ip addr で SSH 制限、転送無効、IPv6 無効、有線未設定を確認。
- Secrets ファイルの所有者・0600、Git 管理対象外、生成された設定に PSK が直接含まれないことを確認。値自体をログに出さない。
- git pull と nixos-rebuild build/switch を確認。
- 失敗時はコンソールからロールバックまたは再構築。

## 技術的負債・確認待ち（機能変更は別 PR）

優先度高（後続の安全性・運用に関係）:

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
- 当時は install.sh のフェーズ境界整理を検討していた（後に旧方式を廃止）。

M1 の完了判定と後続工程の運用開始ゲートは冒頭を参照。過去のチェックリストは各試験時点の記録であり、最終状態は冒頭の完了記録を正とする。
