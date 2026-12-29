-- 次の予定。始まる前の一定時間だけバーに題と残り時間を出し，まもなく始まるときは中央（lib/island.luau）にも出す。
-- クリックでカレンダーを開く。中央の知らせを押すと，場所に URL があればそれを，無ければカレンダーで予定を開く
-- （OmniWM からは予定の URL 欄とメモが読めないので，そこに書かれた会議の URL は拾えない）。
-- 何分前から出すかは shell.luau の widgets["next-event"] で変えられる。
interval = 10

local look = require("../lib/look")
local calendar = require("../lib/calendar")
local island = require("../lib/island")

-- 始まってからもしばらくは "Now" と出しておく
local LINGER_SECONDS = 5 * 60

-- 同じ予定が複数のカレンダーに入っていることがあるので，id ではなく時刻と題で見分ける
local function key(event)
    return string.format("%d %s", event.start, event.title)
end

local function minutes(ctx, name: string, default: number)
    return tonumber((ctx.data.settings or {})[name]) or default
end

local function left(seconds: number)
    local value = math.ceil(seconds / 60)
    if value <= 0 then return "Now" end
    return if value < 60 then value .. "m" else string.format("%dh %dm", math.floor(value / 60), value % 60)
end

-- render は画面ごとに呼ばれ，読み直しでも最初からになるので，知らせた予定は store に覚えておく
local function announce(event, now: number)
    local text = omniwm.store.get("announced")
    local announced = if type(text) == "string" then json.decode(text) else nil
    if type(announced) ~= "table" then announced = {} end
    if announced[key(event)] then return end
    -- 始まった予定はもう知らせないので忘れる
    local kept = { [key(event)] = event.start }
    for id, start in announced do
        if start > now then kept[id] = start end
    end
    omniwm.store.set("announced", json.encode(kept))
    local location = event.location or ""
    local url = string.match(location, "https?://[^%s<>\"]+")
    local body = "Starts in " .. math.ceil((event.start - now) / 60) .. " min"
    if location ~= "" and not url then body ..= " · " .. string.gsub(location, "%s+", " ") end
    island.show{ source = event.calendar .. " · " .. event.time, title = event.title, body = body,
        icon = { symbol = "calendar", color = event.color },
        click = if url then { url = url } else { widget = "next-event", event = "open", value = event.id } }
end

-- trigger は画面ごとに呼ばれるので，同じ依頼の 2 度目からを捨てる
local lastRequest = nil

function trigger(_, event)
    if event.name ~= "open" or not event.value or event.value == lastRequest then return end
    lastRequest = event.value
    local id = string.match(event.value, "^(.+)/%d+$")
    if id then omniwm.run("calendar open " .. id) end
end

function render(ctx)
    local data = ctx.data.calendar
    if not data or data.access ~= "full" then return ui.box{ w = 0, h = 0 } end
    local now = ctx.data.seconds
    local notice = minutes(ctx, "noticeMinutes", 5) * 60
    local shown = nil
    for _, event in data.events do
        local wait = event.start - now
        if not event.allDay and event["end"] > now and wait > -LINGER_SECONDS then
            if wait > 0 and wait <= notice then announce(event, now) end
            -- 始まったばかりの予定より，次に始まるものを優先する
            if not shown or (shown.start <= now and wait > 0 and wait <= notice) then shown = event end
        end
    end
    if not shown or shown.start - now > minutes(ctx, "leadMinutes", 60) * 60 then return ui.box{ w = 0, h = 0 } end

    local scale = look.scale(ctx)
    local text = left(shown.start - now)
    local color = if shown.start - now <= notice then "warning" else "secondaryForeground"
    local props = { gap = 5 * scale, look.barGlyph(ctx, { name = "calendar", size = 14 * scale }) }
    if look.compact and look.compact(ctx) then
        props[2] = look.stacked(ctx, { { text = shown.title, maxWidth = 90 } }, { { text = text, color = color } })
    elseif not ctx.select("bar", "style", "vertical") then
        props[2] = look.text{ text = shown.title, size = 13 * scale, maxWidth = 160 * scale, lines = 1 }
        props[3] = look.text{ text = text, size = 13 * scale, color = color }
    end
    local button = look.bar(ctx, props)
    button.onClick = ui.popout
    button.help = shown.time .. " " .. shown.title
    return button
end

function popout(ctx)
    return calendar.popout(ctx)
end
