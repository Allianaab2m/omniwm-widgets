-- Claude Code の 5 時間セッションの使用率とリセット時刻をバーに「42% ↻22:10」の形で出し，
-- クリックで週ごとの使用率や，リセットまでの残り時間などの詳細を開く。
-- ポップアウトを持てるのは init.luau のウィジェットだけで，外部プログラムを動かせるのは component だけなので，
-- 値の取得は ai-budget（component）に任せ，"shell trigger ai-usage update <JSON>" で受け取る。
local look = require("../lib/look")

local function usage()
    -- store に置くので，読み込み直しても次の更新まで前回の値を出せる
    local text = omniwm.store.get("usage")
    return if type(text) == "string" then (json.decode(text)) else nil
end

local function levelColor(ctx, percent: number): string?
    local settings = ctx.data.settings or {}
    if percent >= (tonumber(settings.criticalPercent) or 90) then
        return "error"
    elseif percent >= (tonumber(settings.warningPercent) or 70) then
        return "warning"
    end
    return nil
end

local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12 }
local MONTH_NAMES = {}
for name, number in MONTHS do MONTH_NAMES[number] = name end

-- /usage のリセット時刻（"Dec 29 at 10:10pm"，"Jan 3, 2027 at 6pm"）を分ける。読めなければ nil
local function parseReset(text)
    if type(text) ~= "string" then return nil end
    local hour, rest = string.match(text, "(%d+)([:%d]*[ap]m)%s*$")
    if not hour then return nil end
    local minute = tonumber(string.match(rest, "^:(%d%d)")) or 0
    local h = (tonumber(hour) :: number) % 12 + (if string.find(rest, "pm", 1, true) then 12 else 0)
    local month, day = string.match(text, "^(%a%a%a)%a* (%d+)")
    return { hour = h, minute = minute, month = if month then MONTHS[month] else nil,
        day = tonumber(day), year = tonumber(string.match(text, ", (%d%d%d%d)")) }
end

local function clock(reset)
    return string.format("%d:%02d", reset.hour, reset.minute)
end

-- 1970-01-01 からの日数（グレゴリオ暦）
local function days(year, month, day)
    local y = if month <= 2 then year - 1 else year
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * ((month + 9) % 12) + 2) / 5) + day - 1
    return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

-- リセットまでの秒数。年は書かれていないことが多いので，今にいちばん近い年とみなす
local function remaining(ctx, reset)
    local now = ctx.data.seconds
    if not reset.month or not reset.day or type(now) ~= "number" then return nil end
    now += ctx.format.offset(now) or 0
    local function at(year)
        return days(year, reset.month, reset.day) * 86400 + reset.hour * 3600 + reset.minute * 60 - now
    end
    if reset.year then return at(reset.year) end
    local year = 1970 + math.floor(now / 86400 / 365.2425)
    local best = at(year)
    for _, candidate in { at(year - 1), at(year + 1) } do
        if math.abs(candidate) < math.abs(best) then best = candidate end
    end
    return best
end

local function resetText(ctx, text)
    local reset = parseReset(text)
    local left = if reset then remaining(ctx, reset) else nil
    if not reset or not left then return "Resets " .. text end
    local date = string.format("%s %d, %s", MONTH_NAMES[reset.month], reset.day, clock(reset))
    if left <= 0 then return "Reset " .. date .. " · waiting for update" end
    local minutes = math.ceil(left / 60)
    local d, h, m = math.floor(minutes / 1440), math.floor(minutes % 1440 / 60), minutes % 60
    local span = if d > 0 then string.format("%dd %dh", d, h)
        elseif h > 0 then string.format("%dh %dm", h, m) else string.format("%dm", m)
    return string.format("Resets %s · %s left", date, span)
end

function trigger(ctx, event)
    if event.name == "update" and event.value and json.decode(event.value) then
        omniwm.store.set("usage", event.value)
        ctx.state.updates = (ctx.state.updates or 0) + 1
    end
end

function render(ctx)
    local data = usage()
    local session = data and data.limits[1]
    local color = if session then levelColor(ctx, session.percent) else "secondaryForeground"
    local scale = look.scale(ctx)
    local reset = if session and (ctx.data.settings or {}).showReset ~= false then parseReset(session.resets) else nil
    local percent = if session then string.format("%d%%", math.round(session.percent)) else "…"
    local props = { gap = 5 * scale, look.barGlyph(ctx, { name = "gauge", size = 14 * scale, color = color }) }
    if reset and look.compact and look.compact(ctx) then
        -- 内蔵ディスプレイでは二段にして幅を詰める（classic/lib/look.luau）
        props[2] = look.stacked(ctx, { { text = percent, color = color } },
            { { text = clock(reset), color = "secondaryForeground" } })
    else
        props[2] = look.text{ text = percent, size = 13 * scale, color = color }
        if reset then
            props[3] = look.text{ text = "↻" .. clock(reset), size = 11 * scale, role = "secondary" }
        end
    end
    local button = look.bar(ctx, props)
    if reset then
        button.help = "5-hour limit resets at " .. clock(reset)
    end
    button.onClick = ui.popout
    return button
end

function popout(ctx)
    local width = look.width
    local inner = width - 24
    local data = usage()
    local panel = { w = width + 28, look.heading("Claude usage") }
    if not data then
        panel[#panel + 1] = look.text{ text = "No data yet", size = 13, role = "secondary" }
        return look.panel(ctx, panel)
    end

    local limits = { w = width, gap = 14 }
    for _, limit in data.limits do
        local row = { w = inner, gap = 6, center = false,
            ui.row{ w = inner, gap = 8,
                look.text{ text = limit.label, size = 13, grow = 1 },
                look.text{ text = string.format("%d%%", math.round(limit.percent)), size = 13 } },
            ui.progress{ value = math.clamp(limit.percent / 100, 0, 1), w = inner, h = 4, radius = 2,
                fill = "foreground/0.08", color = levelColor(ctx, limit.percent) or "accent", animate = "ease" } }
        if limit.resets then
            row[#row + 1] = look.text{ text = resetText(ctx, limit.resets), size = 11, role = "secondary" }
        end
        limits[#limits + 1] = ui.column(row)
    end
    panel[#panel + 1] = look.group(limits)

    if #data.activity > 0 then
        local activity = { w = width, gap = 8 }
        for _, entry in data.activity do
            activity[#activity + 1] = ui.row{ w = inner, gap = 8,
                look.text{ text = entry.label, size = 13, grow = 1 },
                look.text{ text = entry.text, size = 13, role = "secondary" } }
        end
        panel[#panel + 1] = look.group(activity)
    end
    panel[#panel + 1] = look.text{ text = "Updated " .. data.updated, size = 11, role = "secondary" }
    return look.panel(ctx, panel)
end
