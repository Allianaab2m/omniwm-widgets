-- Claude Code の使用率を provider.pl が claude -p "/usage" で取り，表示役の ai-usage ウィジェットへ渡す。
-- 元は AIbar（メニューバーに AI の月額を出していたアプリ）の代わりだったので，名前は ai-budget のまま。
return {
    title = "Claude usage (data)",
    icon = "gauge",
    views = { "bar" },
    capabilities = {
        provider = true,
    },
    provider = {
        command = { "provider.pl" },
    },
    options = {
        refreshMinutes = {
            type = "number",
            title = "Refresh every (min)",
            default = 5,
            min = 1,
            max = 1440,
            step = 1,
        },
    },
}
