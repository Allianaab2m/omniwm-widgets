-- GitHub の PR と CI の状態。バーに CI の失敗・実行中・マージできる PR・自分宛てのレビュー依頼の数を出し，
-- クリックで一覧を開く。行を押すと PR をブラウザで開く。
-- しばらく更新の無い PR と Bot からのレビュー依頼は数えず，一覧でも畳んでおく（日数は shell.luau の
-- widgets.github.days で変えられる）。
-- 値は github-watch（component）が取り，"shell trigger github update <JSON>" で分けて届く（lib/parts.luau）。
local look = require("../lib/look")
local parts = require("../lib/parts")

local GROUPS = {
    { id = "failed", title = "CI failed", symbol = "xmark.circle", color = "error" },
    { id = "ready", title = "Ready to merge", symbol = "checkmark.circle", color = "success" },
    { id = "review", title = "Review requested", symbol = "eye", color = "warning" },
    { id = "running", title = "CI running", symbol = "circle.dotted", color = "secondaryForeground" },
    { id = "open", title = "Your other PRs", quiet = true },
    { id = "bots", title = "Review requested by bots", quiet = true, folded = true },
    { id = "old", title = "Stale", quiet = true, folded = true },
}
local WIDTH = 600
local INNER = WIDTH - 24

local function snapshot()
    local text = omniwm.store.get("prs")
    local value = if type(text) == "string" then (json.decode(text)) else nil
    return if type(value) == "table" and type(value.mine) == "table" and type(value.reviews) == "table" then value else nil
end

local function classify(pr)
    if pr.ci == "FAILURE" or pr.ci == "ERROR" then return "failed" end
    if pr.ci == "PENDING" or pr.ci == "EXPECTED" then return "running" end
    if pr.merge == "CLEAN" and not pr.draft then return "ready" end
    return "open"
end

local function grouped(ctx, value)
    local days = tonumber((ctx.data.settings or {}).days) or 14
    local groups = {}
    for _, group in GROUPS do groups[group.id] = {} end
    for _, pr in value.mine do
        table.insert(groups[if pr.age >= days then "old" else classify(pr)], pr)
    end
    for _, pr in value.reviews do
        table.insert(groups[if pr.bot then "bots" elseif pr.age >= days then "old" else "review"], pr)
    end
    return groups
end

local pending = {}

function trigger(ctx, event)
    if event.name ~= "update" or not event.value then return end
    local items, extra = parts.receive(pending, event.value)
    if items then
        local value = { mine = {}, reviews = {}, updated = extra.updated }
        -- author はレビュー依頼にだけ付いている
        for _, pr in items do table.insert(if pr.author then value.reviews else value.mine, pr) end
        omniwm.store.set("prs", json.encode(value))
        ctx.state.updates = (ctx.state.updates or 0) + 1
    end
end

function render(ctx)
    local value = snapshot()
    local groups = if value then grouped(ctx, value) else {}
    local scale = look.scale(ctx)
    local props = { gap = 5 * scale,
        look.barGlyph(ctx, { name = "arrow.triangle.pull", size = 14 * scale,
            color = if value then nil else "secondaryForeground" }) }
    local help = {}
    for _, group in GROUPS do
        local count = #(groups[group.id] or {})
        if count > 0 and not group.quiet then
            props[#props + 1] = ui.row{ key = group.id, gap = 2 * scale,
                look.glyph{ name = group.symbol, size = 11 * scale, color = group.color },
                look.text{ text = tostring(count), size = 13 * scale, color = group.color } }
            help[#help + 1] = group.title .. " " .. count
        end
    end
    local button = look.bar(ctx, props)
    button.onClick = ui.popout
    button.help = if #help > 0 then "GitHub: " .. table.concat(help, ", ") else "GitHub"
    return button
end

-- 行の右端に出す，次に何が要るか
local function note(pr)
    if pr.author then return pr.author, "secondaryForeground" end
    if pr.merge == "DIRTY" then return "Conflicts", "warning" end
    if pr.decision == "CHANGES_REQUESTED" then return "Changes", "warning" end
    if pr.unresolved > 0 then return pr.unresolved .. " unresolved", "warning" end
    if pr.draft then return "Draft", "secondaryForeground" end
    if pr.decision == "REVIEW_REQUIRED" then return "Needs review", "secondaryForeground" end
    if pr.decision == "APPROVED" then return "Approved", "success" end
    return "", "secondaryForeground"
end

local function row(pr)
    local text, color = note(pr)
    return ui.row{ key = pr.url, w = INNER, gap = 8, pad = 4, radius = 6, hover = look.hover, cursor = "pointer",
        help = pr.title,
        onClick = function(ctx)
            local _, err = omniwm.open(pr.url)
            ctx.state.problem = if err then "Couldn’t open: " .. err else nil
        end,
        look.text{ text = pr.repo .. " #" .. pr.number, size = 12, role = "secondary", w = 118, maxWidth = 118, lines = 1 },
        look.text{ text = pr.title, size = 13, maxWidth = INNER - 118 - 84 - 32, lines = 1 },
        ui.box{ grow = 1, h = 1 },
        look.text{ text = text, size = 11, color = color, maxWidth = 84, lines = 1 } }
end

function popout(ctx)
    local value = snapshot()
    local panel = { w = WIDTH + 28, look.heading("GitHub") }
    if not value then
        panel[#panel + 1] = look.text{ text = "No data yet", size = 13, role = "secondary" }
        return look.panel(ctx, panel)
    end
    if ctx.state.problem then
        panel[#panel + 1] = look.text{ text = ctx.state.problem, size = 12, color = "warning", maxWidth = WIDTH, lines = 3 }
    end
    local groups = grouped(ctx, value)
    for _, group in GROUPS do
        local list = groups[group.id]
        if #list > 0 then
            local key = "show_" .. group.id
            local open = not group.folded or ctx.state[key] == true
            local rows = { key = group.id, w = WIDTH, gap = 2 }
            if group.folded then
                rows[1] = ui.row{ w = INNER, gap = 6, pad = 4, radius = 6, hover = look.hover, cursor = "pointer",
                    onClick = function(next) next.state[key] = not open end,
                    look.text{ text = group.title .. " " .. #list, size = 11, role = "secondary", grow = 1 },
                    look.glyph{ name = if open then "chevron.up" else "chevron.down", size = 10,
                        color = "secondaryForeground" } }
            else
                rows[1] = look.text{ text = group.title, size = 11, color = group.color or "secondaryForeground" }
            end
            if open then
                for _, pr in list do rows[#rows + 1] = row(pr) end
            end
            panel[#panel + 1] = look.group(rows)
        end
    end
    panel[#panel + 1] = look.text{ text = "Updated " .. tostring(value.updated), size = 11, role = "secondary" }
    return look.panel(ctx, panel)
end
