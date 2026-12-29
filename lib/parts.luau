-- 一覧を "shell trigger <widget> <event> <JSON>" で渡すとき，値の上限（4096 バイト）に収まるよう分けて送り，
-- 受け取った側でつなぎ直す。上限を超えると omniwm.run がエラーになり，送った component ごと止まる。
local LIMIT = 3600 -- 分割の番号などを足しても 4096 に収まる大きさ

local parts = {}
local serial = 0

-- items を分けて送る。extra はどの分にも付けて送る小さな表
function parts.send(widget: string, event: string, items, extra)
    local chunks = { {} }
    local size = #assert(json.encode(extra))
    local base = size
    for _, item in items do
        local bytes = #assert(json.encode(item)) + 1
        if size + bytes > LIMIT and #chunks[#chunks] > 0 then
            chunks[#chunks + 1] = {}
            size = base
        end
        table.insert(chunks[#chunks], item)
        size += bytes
    end
    serial += 1
    -- 読み直しで番号が 1 に戻っても，途中まで届いていた古いものと混ざらないようにする
    local id = string.format("%d-%d", serial, math.random(1, 1000000))
    for index, chunk in chunks do
        omniwm.run(string.format("shell trigger %s %s %s", widget, event, assert(json.encode({
            id = id, index = index, count = #chunks, extra = extra, items = if #chunk > 0 then chunk else nil }))))
    end
end

-- 1 つ分を pending に足し，全部そろったら items と extra を返す。trigger は画面ごとに呼ばれるので，
-- 同じ分が何度来てもよいようにしてある
function parts.receive(pending, text: string)
    local value = json.decode(text)
    if type(value) ~= "table" or type(value.index) ~= "number" or type(value.count) ~= "number" then return nil end
    if pending.id ~= value.id then
        pending.id, pending.chunks = value.id, {}
    end
    pending.chunks[value.index] = value.items or {}
    local items = {}
    for index = 1, value.count do
        if not pending.chunks[index] then return nil end
        for _, item in pending.chunks[index] do items[#items + 1] = item end
    end
    return items, value.extra
end

return parts
