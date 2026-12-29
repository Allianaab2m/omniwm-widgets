-- provider.pl と表示役の github ウィジェットをつなぎ，PR の一覧を渡すだけの component。
-- CI が終わったときとレビューが付いたときは，lib/island.luau で中央にも出す。
-- ふだんは何も描かず，値を取れないときだけバーに理由を出す。
local island = require("../lib/island")
local parts = require("../lib/parts")

local CI = {
    SUCCESS = { symbol = "checkmark.circle", color = "#30d158", text = "CI passed" },
    FAILURE = { symbol = "xmark.circle", color = "#ff453a", text = "CI failed" },
    ERROR = { symbol = "xmark.circle", color = "#ff453a", text = "CI failed" },
}
local REVIEW = {
    APPROVED = { symbol = "checkmark.seal", color = "#30d158", text = "approved" },
    CHANGES_REQUESTED = { symbol = "exclamationmark.bubble", color = "#ff9f0a", text = "requested changes" },
    COMMENTED = { symbol = "text.bubble", color = "#64d2ff", text = "left a review" },
}

local function show(pr, look, text)
    island.show{ source = pr.repo .. " #" .. pr.number, title = text, body = pr.title,
        icon = { symbol = look.symbol, color = look.color }, click = { url = pr.url } }
end

local function announce(state, list)
    -- 一覧から外れて戻ってきた PR を新着と間違えないよう，前の記録は消さずに上書きする
    local seen = state.seen or {}
    state.seen = seen
    for _, pr in list do
        local before = seen[pr.url]
        local ci = CI[pr.ci]
        local review = if type(pr.review) == "table" then pr.review else nil
        -- 初めて見る PR は，起動時に全部出てしまうので記録だけする
        if before then
            -- 1 分の間に始まって終わった CI も拾えるよう，コミットが変わったかも見る
            if ci and (before.ci ~= pr.ci or before.commit ~= pr.commit) then show(pr, ci, ci.text) end
            if review and REVIEW[review.state] and review.at > before.reviewAt then
                show(pr, REVIEW[review.state], review.author .. " " .. REVIEW[review.state].text)
            end
        end
        seen[pr.url] = { ci = pr.ci, commit = pr.commit,
            reviewAt = if review then review.at elseif before then before.reviewAt else "" }
    end
end

return {
    receive = function(instance, event)
        if event.name == "prs" then
            announce(instance.state, event.value.mine)
            local items = {}
            for _, pr in event.value.mine do
                -- 表示に使わないものは送らない
                items[#items + 1] = { url = pr.url, repo = pr.repo, number = pr.number, title = pr.title, age = pr.age,
                    draft = pr.draft, ci = pr.ci, decision = pr.decision, merge = pr.merge, unresolved = pr.unresolved }
            end
            for _, pr in event.value.reviews do items[#items + 1] = pr end
            parts.send("github", "update", items, { updated = event.value.updated })
        end
    end,
    views = {
        bar = function(ctx)
            local provider = assert(ctx.instance).provider
            local text, color
            if provider.status == "not_approved" then
                -- OmniWM の確認ダイアログか Settings > Network & Permissions > Programs で許可が要る
                text, color = "approve", "warning"
            elseif provider.state.error or provider.status == "failed" or provider.status == "exited" then
                text, color = "error", "error"
            else
                return ui.box{ w = 0, h = 0 }
            end
            return ui.row{
                gap = 4,
                pad = 4,
                radius = 6,
                help = provider.state.error or provider.error,
                ui.symbol{ name = "arrow.triangle.pull", size = 13, color = color },
                ui.text{ text = text, size = 13, color = color },
            }
        end,
    },
}
