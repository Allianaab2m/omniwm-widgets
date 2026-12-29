return {
    -- 行を押したとき，herdr-watch の provider（このマシンの中）に切り替えを頼むため
    capabilities = {
        network = { "127.0.0.1" },
        purpose = "一覧の行を押したとき，このマシンで動いている herdr-watch に切り替えを頼みます。外部とは通信しません。",
    },
}
