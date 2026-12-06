# ops-nixos-gateway

宅内エージェントクラスタの独立したゲートウェイ gw0 の構成。M1 は SSH 管理経路の確立まで。ルーティング、NAT、DHCP/DNS 配信は未実装であり、クラスタを接続して運用しないこと。

現在の進捗・残項目: [M1 status](docs/m1-status.md)。後続計画: [Gateway roadmap](docs/roadmap.md)。

## 初期構築

64-bit UEFI の NixOS Minimal ISO（LIVA ではテキストモード強制版）から起動し、有線を宅内 LAN に接続する。物理無線 NIC と有線 NIC が各1台、16 GiB 以上の非USB内蔵ディスクが1台必要。192.168.1.7 は予約済みであること。WPA2-PSK 対応 AP が必要。

**警告: 対象ディスクの全データを消去する。バックアップを取得し、ローカルコンソールから実施すること。**

    curl -fL https://raw.githubusercontent.com/js4000all/ops-nixos-gateway/main/install.sh -o /tmp/install.sh
    sudo bash /tmp/install.sh

もしくは、

```
curl -fL https://x.gd/ENsLk -o /tmp/install.sh
```

SSID とパスフレーズを入力し、案内に従って有線ケーブルを抜く。無線認証・HTTPS 疎通・Flake 評価後に対象ディスクの消去確認が表示される。完了後 USB を抜き再起動。

SSID は現実装では ASCII 英数字・空白・ピリオド・アンダースコア・ハイフンのみ。認証情報は root 専用 /var/lib/gateway-secrets/wifi に保存し、Git/Nix Store に含めない。再構築には再入力が必要。失敗後は同じ Live ISO セッション内で再試行できる。

## Bootstrap の再試行

自動取得したリポジトリは root 専用の `/run/ops-nixos-gateway/repo` に保持する。再試行ではブランチとコミットを表示し、デフォルトでネットワーク取得なしに再利用する。再起動するとキャッシュは失われる。

    sudo bash /tmp/install.sh

強制更新（Internet 接続が必要）:

    sudo env GW0_REPO_REFRESH=1 bash /tmp/install.sh

別ブランチの場合はスクリプトの取得元と GW0_REPO_REF を一致させる。キャッシュが異なるブランチの場合は更新を選択する。

    sudo env GW0_REPO_REF=feat/bootstrap-repo-cache bash /tmp/install.sh

既に取得した信頼できるクリーンな Git checkout を明示的に使用する場合:

    sudo env GW0_REPO_DIR=/path/to/checkout GW0_REPO_REF=main bash /path/to/checkout/install.sh

指定 checkout は自動更新せず、指定ブランチと一致する必要がある。root で実行するため、信頼できる管理者の管理下にある checkout のみ使用すること。インストール用には別の一時 checkout を作り、実機設定・認証情報はキャッシュへ書き込まない。有線が既に切断されていれば取り外し操作は省略される。依存パッケージ取得には引き続き無線経由の Internet 接続が必要。前回の処理がまだ実行中の場合は終了させてから再試行する。

## 通常運用

    ssh user1@192.168.1.7
    cd /etc/nixos
    sudo git status -sb
    sudo git pull --rebase
    sudo nixos-rebuild build --flake .#gw0
    sudo nixos-rebuild switch --flake .#gw0

初期構築時に gw0-local ブランチへ実機設定をコミットする。push はローカル設定で抑止する。テストブランチから導入した場合、マージ後は origin/main を上流に設定し直す。管理者秘密鍵はクラスタへ置かない。ネットワーク変更はローカルコンソールから行う。

## 受入検証（実機で実施・進行中）

- ディスク候補、NIC 検出、誤認証時に消去前に停止することを確認。
- 無線のみでインストール、USB を外して再起動。
- IP が 192.168.1.7/24、デフォルト経路と DNS が 192.168.1.1 であること。
- 管理者鍵で SSH と sudo が成功し、別の鍵・パスワード・root ログインが失敗すること。
- 隔離した有線テストネットワークから SSH が拒否されること（必要に応じテスト端末に静的経路を設定）。
- nft list ruleset、sysctl net.ipv4.ip_forward、ip -6 addr、ip addr で SSH 制限、転送無効、IPv6 無効、有線未設定を確認。
- Secrets ファイルの所有者・0600、Git 管理対象外、生成された設定に PSK が直接含まれないことを確認。値自体をログに出さない。
- git pull と nixos-rebuild build/switch を確認。
- 失敗時はコンソールからロールバックまたは再構築。

依存は ops-nixos-provisioner の lock を初期値としてコピーした独立構成。ディスク定義と Bootstrap の設計を同リポジトリから流用。M1 の実機検証は未完了。
