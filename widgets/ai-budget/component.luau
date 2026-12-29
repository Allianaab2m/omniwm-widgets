-- ai-usage に表示する値を provider.pl から受け取って渡すだけの component。
-- ふだんは何も描かず，provider が動いていないときだけバーに理由を出す。
return {
    receive = function(_, event)
        if event.name == "usage" then
            omniwm.run("shell trigger ai-usage update " .. assert(json.encode(event.value)))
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
                onClick = function()
                    omniwm.provider.send("refresh", {})
                end,
                ui.symbol{ name = "gauge", size = 13, color = color },
                ui.text{ text = text, size = 13, color = color },
            }
        end,
    },
}
