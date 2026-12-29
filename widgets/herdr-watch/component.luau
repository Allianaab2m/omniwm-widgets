-- provider.pl と表示役の herdr ウィジェットをつなぎ，agent の一覧を渡すだけの component。
-- ふだんは何も描かず，provider が動いていないときだけバーに理由を出す。
-- 入力待ちか完了に変わった agent は，macOS の通知を通さず lib/island.luau で中央にすぐ出す。
-- 行を押したときの依頼は，表示役が provider へ直接 HTTP で送る（provider.pl の説明を参照）。
local island = require("../lib/island")
local parts = require("../lib/parts")

-- すぐ次の状態へ移るもの（自動で許可された確認など）は出さないよう，少し待って変わっていないものだけ知らせる
local SETTLE_SECONDS = 0.5
local GHOSTTY = "com.mitchellh.ghostty"
local TEXT = { blocked = "Needs your input", done = "Finished" }

local function announce(instance, agents)
    local state = instance.state
    local previous = state.statuses
    local statuses = {}
    state.statuses = statuses
    for _, agent in agents do
        statuses[agent.pane] = agent.status
        local before = previous and previous[agent.pane]
        -- 初めて見る agent は，起動時に全部出てしまうので記録だけする
        if before and before ~= agent.status and TEXT[agent.status] then
            local _, err = omniwm.after(SETTLE_SECONDS, function()
                if state.statuses and state.statuses[agent.pane] == agent.status then
                    island.show{ source = "herdr · " .. agent.workspace, title = TEXT[agent.status], body = agent.title,
                        icon = { app = GHOSTTY }, click = { widget = "herdr", event = "focus", value = agent.pane },
                        -- いま見ている agent なら知らせるまでもない
                        quietIn = if agent.focused then GHOSTTY else nil }
                end
            end)
            if err then omniwm.log("herdr-watch: could not schedule: " .. tostring(err)) end
        end
    end
end

return {
    receive = function(instance, event)
        if event.name == "agents" then
            if type(event.value.agents) == "table" then
                announce(instance, event.value.agents)
            else
                instance.state.statuses = nil
            end
            local running = type(event.value.agents) == "table"
            parts.send("herdr", "update", if running then event.value.agents else {},
                { running = running, port = event.value.port, token = event.value.token })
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
                ui.symbol{ name = "terminal", size = 13, color = color },
                ui.text{ text = text, size = 13, color = color },
            }
        end,
    },
}
