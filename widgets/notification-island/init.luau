-- 新着の通知を，画面の上端中央（ノッチのある画面ではノッチの下）に数秒だけ出す island。
-- ふだんは何も描かない。クリックで通知元のアプリを開き，カーソルを載せている間は消えない。
-- 続けて届いたら順に出し，待っている分は後ろに重なったカードとして下から覗かせる。出す秒数と幅は shell.luau の widgets["notification-island"] で変えられる。
-- macOS 標準のバナーは消せないので，二重になるアプリはシステム設定で通知スタイルを「なし」にする。
-- macOS の通知のほか，ほかのウィジェットが lib/island.luau で渡したもの（herdr の agent や GitHub の CI など）も出す。
-- 文言・アイコン・押したときの動きは渡す側が決め，ここは並べて描くだけにする。
-- 曲が替わったときは，再生中の情報を見て，両脇へ伸びる形でジャケット・曲名・アーティストをすぐ出す（遅れて届くプレーヤー自身の通知は出さない）。
-- 形は 2 つ。ふつうは下へ開くカードで，渡す側が style = "side" とすると，ノッチの両脇へ伸びる 1 行になる。
-- 動きは Dynamic Island に寄せている。黒い形はノッチ（無い画面では上端の小さな形）から弾んで広がり，
-- 消えるときは中身が先に引っ込んでから，弾まずに元の大きさへ吸い込まれる。薄くなって消えることはしない
local look = require("../lib/look")

local OPEN = { response = 0.46, bounce = 0.24 }
local CLOSE = { response = 0.40, bounce = 0 }
local CLOSE_SECONDS = 0.5 -- CLOSE が落ち着くまで。これを過ぎたら描くのをやめる
local SOLID = { opacity = 1, animate = "none" }
local EAR = 8 -- 上端の両脇で画面の縁になじませる，内向きの丸みの半径
-- 後ろに重ねるカード。手前から順に，下へ覗く量・左右の引っ込み・色
local LAYERS = {
    { drop = 8, inset = 14, fill = "#2a2a2d" },
    { drop = 15, inset = 30, fill = "#1d1d20" },
}
-- style が side のとき。ノッチの無い画面では，この高さと中央の間を使う
local SIDE_HEIGHT, SIDE_GAP = 32, 24
-- 収まらない文字は，少し止めてから端まで流し，また少し止める。流す速さ（pt/秒）と，長すぎるときの上限（秒）
local SLIDE_WAIT, SLIDE_SPEED, SLIDE_LIMIT = 1.0, 40, 8
-- 1 回の動きは 2 秒あまりで打ち切られるので，長く流すときはこの長さ（秒）以下に分けてつなぐ
local SLIDE_STEP = 1.5
local FOREGROUND = "#f6f6f7"
local SECONDARY = "#a7a9b2"
-- これより古い通知は，初めて見る ID でも新着として扱わない（読み込みの遅れや復元で溢れないように）
local FRESH_SECONDS = 60
local QUEUE_LIMIT = 5
-- 曲送りを続けたときに途中の曲を出さず，ジャケットが新しい曲のものに替わるのも待つ
local TRACK_SETTLE_SECONDS = 0.6
local RECENT_TRACKS = 20
-- 音楽プレーヤーの曲は，アルバム名が無くても（アップロードした曲など）曲とみなす
local PLAYERS = { ["com.apple.music"] = true, ["com.spotify.client"] = true }
local serial = 0

local function cancel(state)
    if state.timer then
        state.timer:cancel()
        state.timer = nil
    end
end

local function after(state, seconds, action)
    cancel(state)
    local timer, err = omniwm.after(seconds, function()
        state.timer = nil
        action()
    end)
    state.timer = timer
    if not timer then
        omniwm.log("notification-island could not schedule: " .. tostring(err))
        state.current, state.phase = nil, nil
    end
end

local advance

local function schedule(state, seconds)
    cancel(state)
    if state.hovered then return end
    after(state, seconds, function()
        -- 文字を流し終えるまでは消さない。hold は描くときに決まる（sideContent）
        local item = state.current
        local rest = if item and item.hold and not item.extended then item.hold - seconds else 0
        if rest > 0 then
            item.extended = true
            after(state, rest, function() advance(state, seconds) end)
        else
            advance(state, seconds)
        end
    end)
end

-- phase は opening（元の大きさで 1 度描く）→ open → closing（元の大きさへ縮む）→ nil
function advance(state, seconds)
    local following = table.remove(state.queue, 1)
    if following then
        local visible = state.phase ~= nil
        state.current = following
        if visible then
            -- 出ている（縮みかけている）ところへ次が来たら，閉じずに中身だけ入れ替える
            following.raised = true
            state.phase = "open"
            schedule(state, seconds)
        else
            state.phase = "opening"
            after(state, 0.03, function()
                state.phase = "open"
                schedule(state, seconds)
            end)
        end
    elseif state.current and state.phase ~= "closing" then
        state.phase = "closing"
        state.hovered = false
        after(state, CLOSE_SECONDS, function()
            state.current, state.phase = nil, nil
        end)
    end
end

local function plain(value)
    if type(value) ~= "string" or not utf8.len(value) then return "" end
    -- %s は「だ」などの UTF-8 の途中のバイト（0xA0）まで空白とみなして文字を壊すので，ASCII の空白だけを並べる
    return (string.gsub(value, "[ \t\r\n]+", " "))
end

local function snapshot(value, item)
    local name = item.bundle
    for _, app in value.apps or {} do
        if app.bundle == item.bundle then
            name = app.name or name
            break
        end
    end
    local title, subtitle, body = plain(item.title), plain(item.subtitle), plain(item.body)
    if title == "" then title = name end
    if subtitle ~= "" then body = if body ~= "" then subtitle .. " — " .. body else subtitle end
    -- bundle があるのは macOS の通知だけ。通知センターから消えたら引っ込めるのと，ジャケットを探すのに使う
    return { id = item.id, bundle = item.bundle, source = name, title = title, body = body,
        icon = { app = item.bundle }, click = if item.actionsSupported then { app = item.bundle } else nil }
end

local function trackKey(bundle, title)
    return string.lower(bundle) .. "\n" .. title
end

local function showTrack(state, track, seconds)
    for index = #state.queue, 1, -1 do
        if state.queue[index].player then table.remove(state.queue, index) end
    end
    serial += 1
    track.id = "track" .. serial
    if not state.current or state.phase == "closing" or state.current.player then
        -- 前の曲が出ているなら，待たずに入れ替える
        table.insert(state.queue, 1, track)
        advance(state, seconds)
    else
        state.queue[#state.queue + 1] = track
    end
end

-- 曲が替わったら出す。ほかのアプリでは，アルバム名の無いもの（ブラウザの動画など）を曲とみなさない
local function watchTrack(ctx, seconds)
    local state = ctx.state
    local function media(field) return ctx.select("media", field) end
    local title, album, bundle = plain(media("title")), plain(media("album")), media("bundle")
    local ready = media("playing") == true and title ~= "" and type(bundle) == "string"
        and (album ~= "" or PLAYERS[string.lower(bundle)] == true)
    if not ready then
        state.track = state.track or ""
        return
    end
    local key = trackKey(bundle, title)
    local first = state.track == nil
    if state.track == key then return end
    state.track = key
    state.recentTracks = state.recentTracks or {}
    table.insert(state.recentTracks, key)
    if #state.recentTracks > RECENT_TRACKS then table.remove(state.recentTracks, 1) end
    if state.trackTimer then state.trackTimer:cancel() end
    state.trackTimer = nil
    -- 読み込んだときに流れていた曲と，プレーヤーを見ているときは出さない
    if first or string.lower(ctx.data.bundle or "") == string.lower(bundle) then return end
    local artist, app = plain(media("artist")), plain(media("app"))
    local track = { player = bundle, source = if app ~= "" then app else bundle, title = title,
        body = if artist ~= "" then artist else album,
        icon = { app = bundle }, click = { command = "media open" }, side = true }
    local timer, err = omniwm.after(TRACK_SETTLE_SECONDS, function()
        state.trackTimer = nil
        showTrack(state, track, seconds)
    end)
    state.trackTimer = timer
    if not timer then omniwm.log("notification-island could not schedule a track: " .. tostring(err)) end
end

local function reconcile(ctx, seconds)
    local state = ctx.state
    local value = ctx.data.notifications
    state.queue = state.queue or {}
    if not value or (value.state ~= "ready" and value.state ~= "empty" and value.state ~= "incomplete") then
        return
    end
    local first = state.seen == nil
    local previous = state.seen or {}
    local seen = {}
    -- 一部しか読めなかったときは前の記録も残し，次に全部読めたときに新着扱いしない
    if not value.membershipComplete then
        for id in previous do seen[id] = true end
    end
    local fresh = {}
    for _, item in value.items or {} do
        seen[item.id] = true
        if not first and not previous[item.id] then
            -- data.seconds を読むと毎秒描き直されるので，新しい ID があったときだけ読む
            local now = ctx.data.seconds
            if type(item.date) ~= "number" or type(now) ~= "number" or now - item.date < FRESH_SECONDS then
                fresh[#fresh + 1] = item
            end
        end
    end
    state.seen = seen
    table.sort(fresh, function(a, b) return (a.date or 0) < (b.date or 0) end)
    for _, item in fresh do
        -- 曲替わりとしてもう出したもの
        if not table.find(state.recentTracks or {}, trackKey(item.bundle, plain(item.title))) then
            state.queue[#state.queue + 1] = snapshot(value, item)
        end
    end
    while #state.queue > QUEUE_LIMIT do table.remove(state.queue, 1) end
    if value.membershipComplete then
        for index = #state.queue, 1, -1 do
            if state.queue[index].bundle and not seen[state.queue[index].id] then table.remove(state.queue, index) end
        end
        -- 出ている間に通知センター側で消されたら，こちらも引っ込める
        if state.current and state.phase ~= "closing" and state.current.bundle and not seen[state.current.id] then advance(state, seconds) end
    end
    if (not state.current or state.phase == "closing") and #state.queue > 0 then advance(state, seconds) end
end

-- 曲替わりか，プレーヤーの通知ならジャケットを返す。通知に付いてくる画像は OmniWM から読めないので，
-- 再生中の情報から取る。曲名が違えばもう次の曲なので使わない
local function artwork(ctx, item)
    local bundle = item.player or item.bundle
    if not bundle then return nil end
    local playing = ctx.select("media", "bundle")
    if type(playing) == "string" and string.lower(playing) == string.lower(bundle)
        and plain(ctx.select("media", "title")) == item.title then
        return ctx.select("media", "artwork")
    end
    return nil
end

-- 上端の両脇は外へ広がる丸み，下の 2 つは内へ丸い角。どの大きさでも命令の並びを変えず，間をなめらかにつなぐ
local function outline(width, height, radius)
    local e = math.min(EAR, height / 2)
    local r = math.min(radius, (width - 2 * e) / 2, height - e)
    local left, right = e, width - e
    return string.format("M0 0 Q%.2f 0 %.2f %.2f V%.2f Q%.2f %.2f %.2f %.2f H%.2f Q%.2f %.2f %.2f %.2f V%.2f Q%.2f 0 %.2f 0 Z",
        left, left, e, height - r, left, height, left + r, height,
        right - r, right, height, right, height - r, e, right, width)
end

-- 両脇へ伸びる形の中身。ノッチを挟んで左右を同じ幅にし，その幅と行を返す
local function sideContent(ctx, item, cover, gap: number, height: number, available: number)
    local style = { font = look.text{ text = "", size = 13 }.font, size = 13, weight = "semibold" }
    local function measure(text) return (ctx.format.measure(text, style)) end
    local icon, space, pad = if cover then 24 else 20, 8, 14
    -- 端数で枠を超えると置き場所を決められなくなるので，枠より少し内側で止める
    local limit = math.floor((available - gap) / 2) - 2 * pad - 2
    local wing = math.min(limit, math.ceil(math.max(icon + space + measure(item.title), measure(item.body)))) + 2 * pad
    -- 収まらない方だけを流す。両方なら同じ時間で端に着く
    local titleWidth, bodyWidth = wing - 2 * pad - icon - space, wing - 2 * pad
    local titleOver = math.max(0, math.ceil(measure(item.title)) - titleWidth)
    local bodyOver = math.max(0, math.ceil(measure(item.body)) - bodyWidth)
    local state = ctx.state
    local duration = math.min(SLIDE_LIMIT, math.max(titleOver, bodyOver) / SLIDE_SPEED)
    local steps = math.max(1, math.ceil(duration / SLIDE_STEP))
    local progress = if state.slide and state.slide.id == item.id then state.slide.step / steps else 0
    if duration > 0 and state.phase == "open" and not item.hold then
        item.hold = SLIDE_WAIT + duration + SLIDE_WAIT
        local function slide(step: number, wait: number)
            local timer, err = omniwm.after(wait, function()
                -- state から取り出した表は同じ物でも == にならないので，ID で比べる
                if not state.current or state.current.id ~= item.id then return end
                state.slide = { id = item.id, step = step }
                if step < steps then slide(step + 1, duration / steps) end
            end)
            if not timer then omniwm.log("notification-island could not schedule a slide: " .. tostring(err)) end
        end
        slide(1, SLIDE_WAIT)
    end
    local function text(value, color, width: number, over: number)
        if over == 0 then
            return look.text{ text = value, size = 13, weight = "semibold", color = color, lines = 1, maxWidth = width + 1 }
        end
        -- scroll の行は，はみ出した中身を切り取るために使う。dx は行の子には効かないので stack に入れる
        return ui.row{ w = width, h = height, scroll = true,
            ui.stack{ w = width + over, h = height,
                look.text{ text = value, size = 13, weight = "semibold", color = color, align = "leading", appear = SOLID,
                    dx = -over * progress,
                    animate = { duration = duration / steps, curve = "linear" } } } }
    end
    -- ノッチの陰から外へ滑り出し，消えるときは陰へ戻る
    local function motion(dx: number)
        return { opacity = 0, dx = dx, delay = 0.08, animate = { response = 0.38, bounce = 0.12 } },
            { opacity = 0, dx = dx, animate = 0.14 }
    end
    local leftIn, leftOut = motion(24)
    local rightIn, rightOut = motion(-24)
    return wing, ui.row{ key = item.id, w = gap + 2 * wing, h = height, gap = 0, align = "top",
        appear = SOLID, exit = { opacity = 0, animate = 0.14 },
        ui.row{ key = "left", w = wing, h = height, gap = 0, appear = leftIn, exit = leftOut,
            ui.box{ w = pad, h = 1 },
            if cover then ui.image{ key = "cover", image = cover, w = icon, h = icon, radius = 5 }
                elseif item.icon.symbol then ui.symbol{ name = item.icon.symbol, w = icon, h = icon, size = 16,
                color = item.icon.color or FOREGROUND }
                else ui.icon{ app = item.icon.app or "", w = icon, h = icon, placeholder = "app.dashed" },
            ui.box{ w = space, h = 1 },
            text(item.title, FOREGROUND, titleWidth, titleOver),
            ui.box{ grow = 1, h = 1 } },
        ui.box{ w = gap, h = 1 },
        ui.row{ key = "right", w = wing, h = height, gap = 0, appear = rightIn, exit = rightOut,
            ui.box{ grow = 1, h = 1 },
            text(item.body, item.icon.color or SECONDARY, bodyWidth, bodyOver),
            ui.box{ w = pad, h = 1 } } }
end

local function run(click)
    if click.command then
        omniwm.run(click.command)
    elseif click.app then
        omniwm.run("notifications open " .. click.app)
    elseif type(click.url) == "string" and string.match(click.url, "^https?://") then
        omniwm.open(click.url)
    elseif string.match(tostring(click.widget), "^[%w%-]+$") and string.match(tostring(click.event), "^[%w%-]+$") then
        serial += 1
        omniwm.run(string.format("shell trigger %s %s %s/%d", click.widget, click.event, tostring(click.value or ""), serial))
    end
end

-- show <JSON>: ほかのウィジェットやシェルから 1 件出す。中身は lib/island.luau の説明を参照
function trigger(ctx, event)
    if event.name ~= "show" or not event.value then return end
    local value = json.decode(event.value)
    if type(value) ~= "table" then return end
    if value.quietIn and value.quietIn == ctx.data.bundle then return end
    local icon = if type(value.icon) == "table" then value.icon else {}
    local click = if type(value.click) == "table" then value.click else nil
    if click then click = { url = click.url, widget = click.widget, event = click.event, value = click.value } end
    local state = ctx.state
    state.queue = state.queue or {}
    serial += 1
    state.queue[#state.queue + 1] = { id = "show" .. serial, source = plain(value.source), title = plain(value.title),
        body = plain(value.body), icon = { app = icon.app, symbol = icon.symbol, color = icon.color }, click = click,
        side = value.style == "side" }
    if not state.current or state.phase == "closing" then advance(state, tonumber((ctx.data.settings or {}).seconds) or 5) end
end

function render(ctx)
    local island = ctx.data.island
    local settings = ctx.data.settings or {}
    local seconds = tonumber(settings.seconds) or 5
    reconcile(ctx, seconds)
    if settings.tracks ~= false then watchTrack(ctx, seconds) end
    local item = ctx.state.current
    if not island or not item then return ui.box{ w = 0, h = 0 } end

    local availableWidth, availableHeight = math.max(1, island.size.w), math.max(1, island.size.h)
    local notch = island.notch
    local width = math.min(availableWidth, math.max(tonumber(settings.width) or 420, if notch then notch.w + 40 else 0))
    local top = if notch then notch.h else 0
    local fullWidth, fullHeight = width + 2 * EAR, math.min(availableHeight, top + (if item.body ~= "" then 76 else 56))
    local cover = artwork(ctx, item)
    local side = nil
    if item.side then
        local wing
        local gap = if notch then notch.w else SIDE_GAP
        fullHeight = if notch then notch.h else SIDE_HEIGHT
        wing, side = sideContent(ctx, item, cover, gap, fullHeight, availableWidth - 2 * EAR)
        fullWidth = gap + 2 * wing + 2 * EAR
    end
    local open = ctx.state.phase == "open"
    local motion = if open then OPEN else CLOSE
    -- 閉じた形。ノッチと同じ大きさなら見えなくなり，無い画面では上端の細い線まで縮む
    local shapeWidth = if open then fullWidth elseif notch then notch.w + 2 * EAR else 150
    local shapeHeight = if open then fullHeight elseif notch then notch.h else 2
    local center = math.clamp(if notch then notch.x + notch.w / 2 else availableWidth / 2,
        fullWidth / 2, availableWidth - fullWidth / 2)
    local imageSize = if cover then 48 else 36
    local textWidth = width - 16 * 2 - imageSize - 12
    local waiting = #ctx.state.queue
    local source = if waiting > 0 then item.source .. "  +" .. waiting else item.source

    local lines = { w = textWidth, gap = 2, center = false,
        look.text{ text = source, size = 11, color = SECONDARY, maxWidth = textWidth, lines = 1 },
        look.text{ text = item.title, size = 13, weight = "semibold", color = FOREGROUND, maxWidth = textWidth, lines = 1 } }
    if item.body ~= "" then
        lines[#lines + 1] = look.text{ text = item.body, size = 12, color = FOREGROUND, maxWidth = textWidth, lines = 1 }
    end

    local panel = { key = "island", w = shapeWidth, h = shapeHeight, align = "top", dx = center - availableWidth / 2,
        -- 指定しないと既定のフェードが付き，広がる間だけ透けて見える
        appear = SOLID, exit = SOLID,
        fill = "#000000", animate = motion, help = if item.side then item.title .. " · " .. item.body else item.body,
        onHover = function(next, event)
            local state = next.state
            if state.phase ~= "open" then return end
            if event.phase == "began" then
                state.hovered = true
                cancel(state)
            elseif event.phase == "ended" then
                state.hovered = false
                if state.current then schedule(state, seconds) end
            end
        end,
        onClick = function(next)
            if next.state.phase ~= "open" then return end
            if item.click then run(item.click) end
            next.state.hovered = false
            advance(next.state, seconds)
        end,
        ui.path{ key = "shape", w = shapeWidth, h = shapeHeight, viewBox = { 0, 0, shapeWidth, shapeHeight }, mask = true,
            d = outline(shapeWidth, shapeHeight, if open and not side then 26 elseif open then 14 else 10), animate = motion } }
    if open and side then
        panel[#panel + 1] = side
    elseif open then
        panel[#panel + 1] = ui.row{ key = item.id, w = width - 32, h = fullHeight - top, gap = 12, align = "top", dy = top,
            -- 入れ替わりのときは，後ろのカードが手前へ上がってくるように下から出す
            appear = if item.raised
                then { opacity = 0, scale = 0.92, dy = 16, delay = 0.06, animate = { response = 0.38, bounce = 0.12 } }
                else { opacity = 0, scale = 0.86, dy = -10, delay = 0.12, animate = { response = 0.38, bounce = 0.12 } },
            exit = { opacity = 0, scale = 0.86, dy = -10, animate = 0.14 },
            if cover then ui.image{ key = "cover", image = cover, w = imageSize, h = imageSize, radius = 8 }
                elseif item.icon.symbol then ui.symbol{ key = "symbol", name = item.icon.symbol, w = imageSize, h = imageSize, size = 28,
                    color = item.icon.color or FOREGROUND }
                else ui.icon{ key = "icon", app = item.icon.app or "", w = imageSize, h = imageSize, placeholder = "app.dashed" },
            ui.column(lines) }
    end
    -- 待っている数だけ下へずらす。待ちが無い間も本体の裏に隠して描いておき，増減をなめらかに動かす
    local root = { w = availableWidth, h = availableHeight, appear = SOLID, exit = SOLID }
    for index = #LAYERS, 1, -1 do
        local layer = LAYERS[index]
        local shown = open and not side and waiting >= index
        root[#root + 1] = ui.box{ key = "layer" .. index, align = "top", dx = center - availableWidth / 2,
            dy = if shown then layer.drop else 0,
            w = shapeWidth - 2 * EAR - 2 * layer.inset, h = shapeHeight, radius = math.min(22, shapeHeight / 2),
            fill = layer.fill, appear = SOLID, exit = SOLID, animate = motion }
    end
    root[#root + 1] = ui.stack(panel)
    return ui.stack(root)
end
