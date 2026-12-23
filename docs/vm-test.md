# 境界 VM テスト（導入試行）

PR #23 の障害系受入を隔離 VM で実施する。実機と同じ gateway/boundary.nix を import する。3 VM の仮想 LAN は実際の宅内 LAN・クラスタ LAN に接続しない。Wi-Fi、物理 NIC、実ルータ、実機の起動・復旧は別途実機受入する。

## Tough / WSL2

WSL 側で `ls -l /dev/kvm`、`grep -m1 -oE 'vmx|svm' /proc/cpuinfo`、`free -h`、`nproc`、`docker context show` を確認する。Docker デーモン側でも KVM が使用可能である必要がある。既存 ISO 用 compose.yaml は変更せず、追加の override を明示的に使う。

```sh
docker compose -f compose.yaml -f compose.vm-test.yaml run --rm --entrypoint sh build -c 'ls -l /dev/kvm; test -r /dev/kvm && test -w /dev/kvm'
docker compose -f compose.yaml -f compose.vm-test.yaml run --rm build build path:.#checks.x86_64-linux.gateway-boundary -L
```

Linux/Nix ホストから直接実行する場合は `nix build path:.#checks.x86_64-linux.gateway-boundary -L`。KVM が使えない場合はまず環境を調査し、TCG 対応は別途検討する。privileged は付与しない。Nix の system-features に kvm が必要なら実際の KVM 動作を確認後に設定する。

SHA-256 形式の Git リポジトリはコンテナ内 Nix 2.28.5 の Git 入力処理で読み込めないため、path: 形式を使用する。作業ツリーを入力にするので、秘密情報や不要な生成物を含めない。

2026-12-16: Tough の標準 WSL2 カーネルで kmod 導入後に sudo modprobe kvm_amd が成功し、/dev/kvm が生成された。Compose コンテナ内 root から読み書き可能。path: 形式で Nix 評価が進み、初回は Python 型チェックで失敗したため None チェックを追加した。修正後のコミット c890d426e270ae8f48375216e9fc7e51853c7a1396801c2f0d21c587ee65038f で初回 VM 試験が合格（運用者提供ログ、test script finished in 130.60s、終了コード 0、3 VM の正常 cleanup）。初版の正常起動、双方向拒否、詐称、reload、異常入力、stop、復旧が合格。KVM アクセラレーションの実使用はログ抜粋からは未確定。

## 受入

初版は正常起動、双方向の拒否とカウンター、詐称、正常 reload、実際の nft ローダーへの異常入力による reload/start 失敗、stop、復旧を試験する。異常入力は VM 内の runtime ファイルだけに注入する。実機で実施しない。

未確認: KVM アクセラレーションの実使用。第2版では両端の ICMP echo request 連続送信（0.1 秒間隔）と両端 tcpdump による非流出確認、正常 reload/stop/start、VM の shutdown/start、specialisation への test 切替・同一構成再適用・元構成復帰を追加した。各端末で送信10件以上、反対側からの受信0件、カーネル capture drop 0 を要求する。第2版は 2026-12-16 に Tough で合格（試験対象先端 9bb884dea4ecc1d7d7862af65a3e90dad68cfe658b4c75feedded89c4adc7a59、運用者提供ログ、test script finished in 286.40s、終了コード 0、endpoint capture and post-transition regression 完了、3 VM cleanup 正常）。両端の送信10件以上・禁止受信0件・capture drop 0 の各 assertion を通過。サンプリング試験であり、全瞬間の非流出を数学的に保証するものではない。初回コールドブート前からの送信およびブートローダー経由の永続世代切替は未試験。追加試験は合格済み。実機構成の同一性も確認済み。残存する実機受入は PR #23 で実施する。結果を記録してから派生 PR を #23 に統合する。

## 実機構成の同一性確認

実機への適用は不要。gw0 の既存 /etc/nixos にあるローカル hardware/network/boot 設定を変えず、PR #23 の先端と PR #24 の先端の各構成について同じ flake.lock とローカル設定で `nix eval --raw path:.#nixosConfigurations.gw0.config.system.build.toplevel.drvPath` を比較する。別の作業コピーを使い、秘密情報はコピー・コミットしない。drvPath が一致しなければ差分を調査し、同一性を確認するまでマージしない。実機に switch/test しない。

2026-12-16 gw0 実測（運用者提供ログ）: PR #23 の 59a021e9a322515752d584612d78b589ec749c3eabb42ef34fc0ee4bbabaeb8c と PR #24 の f05ae5cb822bd85de14a47af14642c8a7f5490d13c1c35a2af2596e778c874c9 を root 権限で別々に checkout。既存の hardware-configuration.nix、network-local.nix、boot-local.nix のみを両方にコピー。flake.lock の diff は空。双方の nix eval 結果は以下と一致し、cmp による判定は PASS: identical system derivation。

```text
/nix/store/cja0x90y651bpc2nw83jpcg5ik6305fv-nixos-system-gw0-26.05.20261102.7dcdd87.drv
```

実機への適用・再起動なし。共通モジュール化の同一性条件は合格。以後の文書のみの変更は試験コードを変更しない。

### KVM 自動ロード

Tough の systemd 有効な Debian WSL2 で `echo kvm_amd | sudo tee /etc/modules-load.d/kvm.conf` を設定。2026-12-16 16:26 JST に Windows 側の `wsl --shutdown` 後の再起動で kvm_amd/kvm/irqbypass、/dev/kvm (root:root 0600)、systemd-modules-load.service の終了コード 0 を確認。再起動後の第2版 VM 試験も合格。デバイス権限は変更不要。QEMU が実際に KVM acceleration を使用したかは提供ログから未確定。


## M2 第2工程後のローカル設定リファクタリング

既定値の境界試験を維持し、別の uplink /26・downlink /27（gw0 は先頭ホストではない）でも同じシナリオを実行する。IPv4 オプションの評価試験では CIDR・送信元範囲・DNS・不正 IPv4・重複・ネットワーク/ブロードキャスト・範囲外ルータを確認する。

Tough / WSL2 のリポジトリ直下では、GNU Make で以下のショートカットを利用できる。

```sh
make test-config  # Nix 設定の評価（KVM 不要）
make test-keys    # 公開鍵入力（ホストの ssh-keygen を使用）
make test-vm      # 既定アドレスの VM 試験
make test-vm-alt  # 変更後アドレスの VM 試験
```

`make test` は上記の全試験を順番に実行し、失敗時は停止する（KVM が必要）。ISO は `make iso` で別途ビルドする。GNU Make を使わない場合、Compose は従来と同様に Nix entrypoint を指定して各チェックを build する。

Linux/Nix ホストでは以下を直接実行できる。

```sh
nix build path:.#checks.x86_64-linux.gateway-network-options -L
nix build path:.#checks.x86_64-linux.gateway-boundary -L
nix build path:.#checks.x86_64-linux.gateway-boundary-alternate -L
sh tests/access-input.sh
```

公開鍵入力試験は ssh-keygen で一時鍵を生成し、有効な複数鍵・CRLF・鍵欠落・空・不正・秘密鍵・試験用空リストを確認する。実際の管理者鍵を使用しない。

今回の作業環境では公開鍵入力試験とシェル構文確認のみ実施済み。Nix 評価・VM・ISO・実機の受入は未実施。マージ前に、上記チェック、実機相当の .env/公開鍵で ISO ビルド、Live の SSH/アドレス確認、gw0 の移行手順による旧構成との比較・SSH と境界の再確認を行う。実機の再インストールやディスク消去は不要。
