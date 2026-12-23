# カスタム ISO のビルド・起動検証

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

## 残項目

- 実機向け NIC・SSID・ディスク・ハードウェア設定を確定する。
- オフラインインストーラーを実装し、Wi-Fi 秘密情報を導入時に取得して Nix Store/Git 外に保存する。初回起動から Wi-Fi 経由の公開鍵 SSH を目指す。USB レスキュー手順も整備する。
- 内蔵ディスクへの導入、再起動、SSH、通常更新は未検証。当時の install.sh はネットワーク方式専用（後に廃止）。
- GitHub Actions のコールドビルド試験は別工程とする。
