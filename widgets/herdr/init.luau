-- herdr の agent の状態。バーに 入力待ち / 完了 / 作業中 の数を出し，クリックで一覧を開く。
-- 行を押すと herdr をその agent に切り替え，Ghostty を前に出す。
-- データの取得と切り替えは herdr-watch（component）の役で，"shell trigger herdr update <JSON>" で分けて受け取る（lib/parts.luau）。
local look = require("../lib/look")
local parts = require("../lib/parts")

local STATUSES = {
    { id = "blocked", title = "Needs input", symbol = "exclamationmark.bubble", color = "warning" },
    { id = "done", title = "Finished", symbol = "checkmark.circle", color = "success" },
    { id = "working", title = "Working", symbol = "circle.dotted", color = "secondaryForeground" },
}
local WIDTH = 400
local INNER = WIDTH - 24

local function snapshot()
    local text = omniwm.store.get("agents")
    return if type(text) == "string" then (json.decode(text)) else nil
end

local function agents()
    local value = snapshot()
    -- herdr が動いていないときは JSON の null が来る
    return if type(value) == "table" and type(value.agents) == "table" then value.agents else nil
end

local function byStatus(list)
    local groups = { blocked = {}, done = {}, working = {}, idle = {} }
    for _, agent in list or {} do
        local group = groups[agent.status] or groups.idle
        group[#group + 1] = agent
    end
    return groups
end

local focus
-- trigger は画面ごとに呼ばれるので，同じ依頼を続けて送らないよう，最後に送った番号を覚える
local lastRequest = nil
local pending = {}

function trigger(ctx, event)
    if event.name == "focus" and event.value then
        -- notification-island から "<pane>/<通し番号>" で来る
        local pane = string.match(event.value, "^(.+)/%d+$")
        if pane and event.value ~= lastRequest then
            lastRequest = event.value
            focus(ctx, pane)
        end
    elseif event.name == "update" and event.value then
        local items, extra = parts.receive(pending, event.value)
        if items then
            omniwm.store.set("agents", json.encode({ agents = if extra.running then items else nil,
                port = extra.port, token = extra.token }))
            ctx.state.updates = (ctx.state.updates or 0) + 1
        end
    end
end

function render(ctx)
    local list = agents()
    local groups = byStatus(list)
    local scale = look.scale(ctx)
    local props = { gap = 5 * scale,
        look.barGlyph(ctx, { name = "terminal", size = 14 * scale,
            color = if list then nil else "secondaryForeground" }) }
    local help = {}
    for _, status in STATUSES do
        local count = #groups[status.id]
        if count > 0 then
            props[#props + 1] = ui.row{ key = status.id, gap = 2 * scale,
                look.glyph{ name = status.symbol, size = 11 * scale, color = status.color },
                look.text{ text = tostring(count), size = 13 * scale, color = status.color } }
            help[#help + 1] = status.title .. " " .. count
        end
    end
    local button = look.bar(ctx, props)
    button.onClick = ui.popout
    button.help = if not list then "herdr is not running"
        elseif #help > 0 then "herdr: " .. table.concat(help, ", ") else "herdr"
    return button
end

-- herdr-watch の provider に，その agent へ切り替えて Ghostty を前に出すよう頼む
function focus(ctx, pane)
    local state = ctx.state
    state.problem = nil
    local value = snapshot()
    if type(value) ~= "table" or type(value.port) ~= "number" or type(value.token) ~= "string" then
        state.problem = "herdr-watch is not running"
        return
    end
    local handle, err = omniwm.http({
        url = string.format("http://127.0.0.1:%d/focus", value.port),
        method = "POST",
        headers = { ["X-Herdr-Token"] = value.token },
        body = pane,
        timeout = 5,
    }, function(result)
        if result.ok then return end
        state.problem = if result.error == "network_not_approved"
            then "Allow the connection to 127.0.0.1 in OmniWM, then try again"
            else "Couldn’t switch: " .. tostring(if result.error == "http_status" then result.text else result.error)
        omniwm.log("herdr: focus failed: " .. tostring(result.error) .. " " .. tostring(result.text))
    end)
    if not handle then state.problem = "Couldn’t switch: " .. tostring(err) end
end

local function row(agent, status)
    return ui.row{ key = agent.pane, w = INNER, gap = 8, pad = 4, radius = 6, hover = look.hover, cursor = "pointer",
        help = agent.title,
        onClick = function(ctx) focus(ctx, agent.pane) end,
        look.glyph{ name = if status then status.symbol else "moon.zzz", size = 12,
            color = if status then status.color else "secondaryForeground" },
        look.text{ text = agent.workspace, size = 12, role = "secondary", w = 104, maxWidth = 104, lines = 1 },
        look.text{ text = agent.title, size = 13, maxWidth = INNER - 150, lines = 1 },
        ui.box{ grow = 1, h = 1 } }
end

function popout(ctx)
    local list = agents()
    local panel = { w = WIDTH + 28, look.heading("herdr") }
    if not list then
        panel[#panel + 1] = look.text{ text = "herdr is not running", size = 13, role = "secondary" }
        return look.panel(ctx, panel)
    end
    if ctx.state.problem then
        panel[#panel + 1] = look.text{ text = ctx.state.problem, size = 12, color = "warning", maxWidth = WIDTH, lines = 3 }
    end
    local groups = byStatus(list)
    for _, status in STATUSES do
        if #groups[status.id] > 0 then
            local rows = { key = status.id, w = WIDTH, gap = 2,
                look.text{ text = status.title, size = 11, role = "secondary" } }
            for _, agent in groups[status.id] do rows[#rows + 1] = row(agent, status) end
            panel[#panel + 1] = look.group(rows)
        end
    end
    if #groups.idle > 0 then
        local open = ctx.state.showIdle == true
        local rows = { key = "idle", w = WIDTH, gap = 2,
            ui.row{ w = INNER, gap = 6, pad = 4, radius = 6, hover = look.hover, cursor = "pointer",
                onClick = function(next) next.state.showIdle = not open end,
                look.text{ text = "Idle " .. #groups.idle, size = 11, role = "secondary", grow = 1 },
                look.glyph{ name = if open then "chevron.up" else "chevron.down", size = 10,
                    color = "secondaryForeground" } } }
        if open then
            for _, agent in groups.idle do rows[#rows + 1] = row(agent, nil) end
        end
        panel[#panel + 1] = look.group(rows)
    end
    return look.panel(ctx, panel)
end
