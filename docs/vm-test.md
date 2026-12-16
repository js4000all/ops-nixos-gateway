# 境界 VM テスト（導入試行）

PR #23 の障害系受入を隔離 VM で実施する。実機と同じ gateway/boundary.nix を import する。3 VM の仮想 LAN は実際の宅内 LAN・クラスタ LAN に接続しない。Wi-Fi、物理 NIC、実ルータ、実機の起動・復旧は別途実機受入する。

## Tough / WSL2

WSL 側で `ls -l /dev/kvm`、`grep -m1 -oE 'vmx|svm' /proc/cpuinfo`、`free -h`、`nproc`、`docker context show` を確認する。Docker デーモン側でも KVM が使用可能である必要がある。既存 ISO 用 compose.yaml は変更せず、追加の override を明示的に使う。

```sh
docker compose -f compose.yaml -f compose.vm-test.yaml run --rm --entrypoint sh build -c 'ls -l /dev/kvm; test -r /dev/kvm && test -w /dev/kvm'
docker compose -f compose.yaml -f compose.vm-test.yaml run --rm build build .#checks.x86_64-linux.gateway-boundary -L
```

Linux/Nix ホストから直接実行する場合は `nix build .#checks.x86_64-linux.gateway-boundary -L`。KVM が使えない場合はまず環境を調査し、TCG 対応は別途検討する。privileged は付与しない。Nix の system-features に kvm が必要なら実際の KVM 動作を確認後に設定する。

## 受入

初版は正常起動、双方向の拒否とカウンター、詐称、正常 reload、実際の nft ローダーへの異常入力による reload/start 失敗、stop、復旧を試験する。異常入力は VM 内の runtime ファイルだけに注入する。実機で実施しない。

未実施: Nix 評価・VM 起動・KVM 動作確認・実機構成の切り出し前後の同一性確認。連続送信による起動/切替中の非流出、受信側キャプチャ、再起動・世代切替試験は初版に含まれず、追加してから PR #23 の受入を確定する。結果を記録してから派生 PR を #23 に統合する。
