# omniwm-widgets

[OmniWM](https://github.com/OmniNull/OmniWM) の OmniShell で使う自作ウィジェット（OmniWM 0.9.5 で確認）．

| 名前 | 役割 |
| --- | --- |
| `notification-island` | 通知と曲替わりを画面の上端中央に出す．下へ開くカードと，ノッチの両脇へ伸びる 1 行の 2 通り．ほかのウィジェットからは `lib/island.luau` で出せる |
| `herdr` + `herdr-watch` | herdr の agent の状態．行を押すとその agent へ飛ぶ |
| `github` + `github-watch` | 自分の PR，CI，レビュー依頼（`gh` を使う） |
| `ai-usage` + `ai-budget` | Claude Code の使用率とリセット時刻（`claude` を使う） |
| `next-event` | 次の予定．始まる 5 分前に中央にも出す |
| `battery-watch` | 残量が 20% と 10% を下回ったら中央に出す |

`+` の右はデータを取る役で，両方を並べる．

## 使い方

`widgets/*` と `lib/*` を `~/.config/omniwm/shell/` の同じ場所へリンクし，`shell.luau` の `trailing` に名前を足す．
`notification-island` は `island.root` に指定する．`provider.pl` を持つものは，初めて動くときと中身が変わったときに OmniWM の許可が要る．

`lib/look` と `lib/calendar` は OmniWM 付属のものを使う．`look.compact` と `look.stacked` があれば狭い画面で二段に組み，無ければ 1 段で出す．

## ライセンス

GPL-2.0-only（OmniWM 付属のウィジェットと同じ）．全文は [LICENSE](LICENSE)．
