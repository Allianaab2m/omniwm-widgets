-- GitHub の PR と CI の状態を provider.pl が gh で取り，表示役の github ウィジェットへ渡す。
return {
    title = "GitHub (data)",
    icon = "arrow.triangle.pull",
    views = { "bar" },
    capabilities = {
        provider = true,
    },
    provider = {
        command = { "provider.pl" },
    },
}
