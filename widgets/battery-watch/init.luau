-- バッテリーが減ったら中央（lib/island.luau）に出す。バーには何も描かない。
-- 1 度の放電につき，low と critical をそれぞれ下回ったときに 1 回ずつ。電源につなぐと次に備えて元に戻る。
-- しきい値は shell.luau の widgets["battery-watch"] で変えられる。
interval = 30

local island = require("../lib/island")

local function announce(level: number, critical: boolean, remaining: number?)
    local body = level .. "%"
    -- 残り時間は，電源を抜いた直後などまだ見積もれないとき 0 になる
    if remaining and remaining > 0 then
        body ..= " · " .. (if remaining >= 60
            then string.format("%dh %dm", math.floor(remaining / 60), remaining % 60) else remaining .. "m")
    end
    island.show{ source = "Battery", title = if critical then "Battery critical" else "Low battery", body = body, style = "side",
        icon = { symbol = if critical then "battery.0percent" else "battery.25percent",
            color = if critical then "#ff453a" else "#ff9f0a" } }
end

function render(ctx)
    local level, power = ctx.data.battery, ctx.data.power
    if level and power then
        local settings = ctx.data.settings or {}
        local low, critical = tonumber(settings.low) or 20, tonumber(settings.critical) or 10
        -- render は画面ごとに呼ばれ，読み直しでも最初からになるので，どこまで知らせたかは store に覚えておく
        local told = omniwm.store.get("told") or "none"
        local now = told
        if power.source == "ac" or ctx.data.charging then
            now = "none"
        elseif level <= critical then
            now = "critical"
        elseif level <= low and told == "none" then
            now = "low"
        end
        if now ~= told then
            omniwm.store.set("told", now)
            if now ~= "none" then announce(level, now == "critical", power.remaining) end
        end
    end
    return ui.box{ w = 0, h = 0 }
end
