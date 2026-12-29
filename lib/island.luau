-- 画面の上端中央（notification-island）に 1 件出す。文言・アイコン・押したときの動きは呼ぶ側が決める。
--
--   island.show{
--       source = "emela #1530",      -- 1 行目に小さく出す，どこからの知らせか
--       title = "...", body = "...", -- body は省ける
--       icon = { symbol = "checkmark.circle", color = "#30d158" }, -- または { app = "<bundle ID>" }
--       click = { url = "https://..." }, -- または { widget = "herdr", event = "focus", value = "..." }。省ける
--       quietIn = "<bundle ID>",     -- このアプリが前面にある間は出さない。省ける
--       style = "side",              -- 下へ開かず，ノッチの両脇へ伸びて 1 行で出す。左にアイコンと title，右に body。
--                                    -- source は出ないので，ひと目で済む短いものに使う。省くと下へ開くカード
--   }
--
-- click で widget を指定すると，そのウィジェットの trigger に "<value>/<通し番号>" が届く。trigger は画面ごとに
-- 呼ばれるので，受け取る側は番号を見て 2 度目からを捨てる。
-- シェルからも同じ表を JSON で渡せる: omniwmctl shell trigger notification-island show '{"title":"..."}'
local LIMIT = 4096 -- trigger の値の上限（バイト）。超えると omniwm.run がエラーになり，呼んだ component ごと止まる

local island = {}

-- 長い文字列を，UTF-8 の文字の途中で切らないように縮める
local function clip(text, bytes: number)
    if type(text) ~= "string" or #text <= bytes then return text end
    local cut = bytes
    while cut > 0 and bit32.band(string.byte(text, cut + 1), 0xC0) == 0x80 do cut -= 1 end
    return string.sub(text, 1, cut) .. "…"
end

function island.show(item)
    local value, err = json.encode({
        source = clip(item.source, 200), title = clip(item.title, 500), body = clip(item.body, 700),
        icon = item.icon, click = item.click, quietIn = item.quietIn, style = item.style,
    })
    if not value or #value > LIMIT then
        omniwm.log("island.show: " .. (err or "too long") .. ": " .. tostring(clip(item.title, 80)))
        return
    end
    -- omniwm.run は render の中からは呼べないので，どこから呼ばれてもよいようにタイマーを挟む
    local timer, problem = omniwm.after(0.01, function()
        omniwm.run("shell trigger notification-island show " .. value)
    end)
    if not timer then omniwm.log("island.show: could not schedule: " .. tostring(problem)) end
end

return island
