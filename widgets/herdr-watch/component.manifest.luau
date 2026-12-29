-- herdr の agent の状態を provider.pl がソケットから取り，表示役の herdr ウィジェットへ渡す。
return {
    title = "herdr (data)",
    icon = "terminal",
    views = { "bar" },
    capabilities = {
        provider = true,
    },
    provider = {
        command = { "provider.pl" },
    },
}
