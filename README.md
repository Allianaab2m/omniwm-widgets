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

## 動き

映っている PR や予定などは見本です．

### 中央の表示（`notification-island`）

続けて届いたものは後ろに重なり，順に出る．

![通知のカードが重なって順に出る](docs/island.gif)

短いものは，ノッチの両脇へ伸びる形で出す（曲替わりと `battery-watch`）．収まらない文字は，消えるまでに端まで流れる．

![曲名とバッテリー残量がノッチの両脇へ伸びて出る](docs/island-side.gif)

### `next-event`

![予定の 5 分前に中央へ知らせが出る](docs/next-event.gif)

### `github`

![PR と CI の一覧が開く](docs/github.gif)

### `herdr`

![agent の一覧が開く](docs/herdr.gif)

### `ai-usage`

![使用率とリセット時刻が開く](docs/ai-usage.gif)

## 使い方

この repo を `~/.config/omniwm/shell/.omniwm-widgets` に clone し，`widgets/*` と `lib/*` を `shell/` の同じ場所へリンクして，`shell.luau` の `trailing` に名前を足す．

```sh
cd ~/.config/omniwm/shell
git clone https://github.com/Allianaab2m/omniwm-widgets .omniwm-widgets
mkdir -p widgets lib
for name in .omniwm-widgets/widgets/* .omniwm-widgets/lib/*.luau; do
  ln -s "../$name" "${name#.omniwm-widgets/}"
done
```

clone を `shell/` の外に置いてリンクすると，OmniWM の監視の上限を超えて，毎秒すべてを見直すようになる（重くなる）．

`notification-island` は `island.root` に指定する．`provider.pl` を持つものは，初めて動くときと中身が変わったときに OmniWM の許可が要る．

`lib/look` と `lib/calendar` は OmniWM 付属のものを使う．`look.compact` と `look.stacked` があれば狭い画面で二段に組み，無ければ 1 段で出す．

## ライセンス

GPL-2.0-only（OmniWM 付属のウィジェットと同じ）．全文は [LICENSE](LICENSE)．
