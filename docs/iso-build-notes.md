# カスタム ISO のビルド・起動検証

## 現行の ISO ビルド・導入の詳細

実行順と設定項目は [README](../README.md) を参照。初代 LIVA のオフライン導入・eMMC 起動は M1 で確認済み。PR #25 では IP・SSH 公開鍵のローカル設定注入とクリーンインストールを確認した（[受入記録](vm-test.md)）。旧ネットワーク方式の install.sh は LIVA で完走未確認のため廃止した。

- Nix Store は Compose の named volume に保持する。flake.lock を使用し、名前付きブランチのコミット済み HEAD をビルドする。完全な Git 履歴が必要。
- コンテナ内 Nix sandbox は無効化しているため、信頼できる checkout のみビルドする。Docker イメージはバージョンタグ固定（digest 固定は未実施）。
- ハードウェア構成は初代 LIVA の実測に基づく gateway/hardware/liva.nix。NIC・ディスク番号は実機で確認し、特に eMMC の番号変動に注意する。別ディスクの自動選択は行わない。
- ISO に gw0 の system closure と disko を含め、/etc/gw0-system に生成済みシステムのパスを記録する。ビルド済み disko スクリプト、Git bundle、実機設定も内包する。
- .env と authorized_keys の設定値は Git 管理外でも ISO/Nix Store に含まれるため、秘密情報を指定しない。公開鍵入力の空行、コメント、末尾の鍵コメントは無視し、鍵本体だけを access-local.nix に生成する。鍵の欠落・空・不正入力は拒否する（明示的な生成試験を除く）。鍵なし ISO は gw0-install が消去前に拒否する。従来の実際の公開鍵は Git 履歴に残り、旧履歴を含む ISO の Git bundle でも参照可能だが、新構成の認可には使わない（履歴は書き換えない）。
- IP は IPv4 のみ。上流ルータは宅内 LAN 内の別の有効なホストとし、両 LAN の重複・ネットワーク/ブロードキャストアドレスの使用を拒否する。CIDR とクラスタ側送信元許容範囲を Nix で導出する。複数 DNS の例: `GW0_NAMESERVERS="192.168.1.1 1.1.1.1"`。

### Live の Wi-Fi・SSH

Live と導入先の SSH は同じローカル公開鍵リストを使用する。WPA2 パスフレーズは非表示で入力する。導出した PSK は Live の /run/gw0-secrets/wifi にのみ保存し、再起動で消える。親ディレクトリは 0700、ファイルは 0600、いずれも wpa_supplicant:wpa_supplicant 所有。接続失敗時は sudo gw0-wifi を再実行する。Live のホスト鍵は再起動で変わり得る。SSH は Wi-Fi 側の宅内 IPv4 からの管理者鍵認証のみ。内蔵ディスクへの書き込みは行わない。

疎通確認: `ip -br addr`、`ip -4 route`、`sudo wpa_cli -i <無線NIC> status`、`sudo nft list ruleset`、`sudo systemctl status sshd wpa_supplicant-<無線NIC>`。通常稼働用 gw0 の構成は変更しない。

#### Live Wi-Fi 実機検証の経緯

2026-12-08 の実機検証では、手動で秘密ファイルの所有者を変更し、サービスに BindReadOnlyPaths=/run/gw0-secrets を追加した状態で Wi-Fi 認証、192.168.1.7/24、無線経由のデフォルト経路、user1 の SSH 接続と sudo -n id の成功を確認した。NixOS 26.05 の wpa_supplicant は専用ユーザーと RootDirectory によるサンドボックスを使用し、secretsFile 自体の bind mount は標準モジュールが生成している。当時の修正では所有権を設定し、userControlled を有効化するが一般ユーザーへの wpa_supplicant グループ付与は行わない。修正版 ISO で手動の chown、ディレクトリ作成、systemd override なしに sudo gw0-wifi から Wi-Fi 接続と user1 の SSH 接続まで成功した。SSH 経由の wpa_cli でも WPA2-PSK、wpa_state=COMPLETED、192.168.1.7 を確認済み。追加 bind mount は不要だった。

接続待機中の初回 wpa_cli が制御ソケット未準備のためエラーを表示したが、その後接続確認に成功した。待機中の stderr を抑制し、待機メッセージとタイムアウト時の診断案内を追加した。また、標準の getty ヘルプを gw0 専用の Wi-Fi / SSH 案内に変更した。後続のオフライン導入試験で Live 起動と複数の管理 PC からの SSH 接続を確認した。表示内容の個別確認と SSH 拒否条件（別鍵、パスワード、root、有線側）は未検証。

旧ネットワーク方式のインストーラーでは通常稼働用の /var/lib/gateway-secrets/wifi は root 所有だったため、オフライン導入ではターゲットのユーザー DB に基づく所有権設定と tmpfiles によって専用サービスユーザーの読み取り権限を確保する。

### オフライン導入の仕組みと障害時の注意

disko の事前生成スクリプトで GPT / ESP 1 GiB / ext4 root を構成する。Live の PSK をターゲットにコピーし、ターゲットのユーザー DB で所有権を設定する。クロージャをローカルストアへ転送後、nixos-install --system で導入する。ネットワークからのパッケージ取得や flake 評価は不要な設計。/etc/nixos には Git bundle と生成済み構成から gw0-local ブランチを復元する。試験ブランチから導入した場合はマージ後に origin/main を上流に変更する。

インストーラーはターゲット内で SSH ホスト鍵を生成し、ED25519 公開鍵の指紋を表示する（実機で成功した手動手順を自動化。main からのクリーンインストールも成功、個別ログは未採取）。完了後は /mnt/boot の EFI ファイルを確認し、表示された指紋を控え、電源を切って USB を外し再起動する。管理 PC で旧 Live ホスト鍵の登録を必要に応じて ssh-keygen -R 192.168.1.7 で削除し、新しい指紋を照合して接続する。失敗時は自動で再消去しない。/mnt とログを確認し、必要に応じ USB から再起動する。

EFI 変数領域は実測 128 KiB 中空き 14 KiB。既存 Debian の Boot0000 / Boot0001 は旧 ESP を参照する。EFI 変数の自動削除は行わない。2026-12-09 の実機試験では LoaderSystemToken 書き込み時に I/O error（ignoring）が出たが、Linux Boot Manager の登録・優先順位変更・eMMC 起動に成功した。原因は未確定。詳細は [M1 status](m1-status.md) を参照。

## 2026-12-08 実機報告

初代 LIVA で Compose 生成 ISO から Welcome to NixOS まで到達。内蔵ディスクへのインストール成功を意味しない。

| 項目 | 実測・報告 |
| --- | --- |
| 初回ビルド | 約 1〜2 時間（主にダウンロード） |
| キャッシュ利用時 | 約 5 分 |
| named volume | 8.813 GB |
| dist の ISO | 約 1.5 GiB（ls -lh 表示） |
| Live 起動 | 成功 |
| GW システムクロージャ | Live 上で参照成功、約 2.2 GB（実機報告） |

ビルド中のピークディスク使用量、GitHub-hosted runner の速度・空き容量は未計測。named volume は生成済み ISO も含み得る。dist へのコピー分も別途必要。キャッシュを保持して再試行する。

## ビルド対象

現在は git archive HEAD によるコミット済みソースのスナップショットを使う。変更はローカルでコミットしてから Compose を実行する。push は不要。未コミット変更を含める機能や警告は未実装。

## USB 作成と起動

1. `cd dist && sha256sum -c gw-installer.iso.sha256` で成果物を確認する。
2. `lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,LABEL,MOUNTPOINTS` で USB の実デバイスを確認し、対象パーティションをアンマウントする。
3. リポジトリルートから以下を実行する（/dev/sdX は例。実デバイスに置換する）。

       sudo dd if=dist/gw-installer.iso of=/dev/sdX bs=4M status=progress conv=fsync

   **指定ディスクのデータは消去される。内蔵ディスクを指定しないこと。** パーティションではなく USB ディスク全体を指定する。Rufus を使用する場合は DD イメージモードを選ぶ。
4. USB を抜き差しし、lsblk -f で ISO9660 と ISO のラベルを確認する。
5. LIVA を USB から UEFI 起動する。GRUB の表示には isoImage.forceTextMode = true が必要と判断し設定済み。nomodeset と multi-user.target は別の段階に作用する。

## initrd で停止する場合

実機で /dev/disk/by-label/nixos-minimal-26.05... の待機タイムアウト、/sysroot/iso と Nix Store の依存失敗、Emergency Shell への遷移が発生した。USB は /dev/sda として認識され、/dev/sda1 は vfat、ラベルは NIXOS-MINIM だった。ISO 展開方式による形式・ラベル不一致と整合する。DD 方式で再試行後、Welcome to NixOS まで到達した。

Emergency Shell では通常環境の ip 等がないことがある。次の読み取り専用コマンドで切り分ける。

    cat /proc/partitions
    ls -l /dev/disk/by-label/
    blkid
    cat /proc/cmdline
    dmesg | grep -Ei 'usb|xhci|ehci|scsi|reset|error'

USB が認識されない場合と、認識されるがラベルが違う場合を区別する。後者では ISO の再ビルドより先に書き込み方式を確認する。画面上の期待ラベル全体は読み取れていないため、固定文字列として扱わない。

## GW クロージャの確認（完了）

Live 環境で次のコマンドを実行する。

```sh
cat /etc/gw0-system
ls -l "$(cat /etc/gw0-system)"
nix --extra-experimental-features nix-command path-info -Sh "$(cat /etc/gw0-system)"
```

2026-12-08 の実機報告では、システムパスの参照とクロージャサイズの取得に成功し、約 2.2 GB と確認された。Live 環境では nix-command の明示的な有効化が必要だった。これはクロージャの参照・サイズ確認であり、全ファイルの内容検証や内蔵ディスクへの導入試験ではない。

Compose による ISO 生成、初代 LIVA での Live 起動、GW クロージャの参照確認までのマイルストーンは達成。M1 全体の完了判定は別途行う。

## 2026-12-08 時点の残項目（履歴）

当時の計画・未検証事項。現在の到達状況は [M1 記録](m1-status.md) と [VM 試験](vm-test.md) を参照。

- 実機向け NIC・SSID・ディスク・ハードウェア設定を確定する。
- オフラインインストーラーを実装し、Wi-Fi 秘密情報を導入時に取得して Nix Store/Git 外に保存する。初回起動から Wi-Fi 経由の公開鍵 SSH を目指す。USB レスキュー手順も整備する。
- 内蔵ディスクへの導入、再起動、SSH、通常更新は未検証。当時の install.sh はネットワーク方式専用（後に廃止）。
- GitHub Actions のコールドビルド試験は別工程とする。
