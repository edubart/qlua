-- Strings of all short lengths through everything in C that copies, hashes or
-- compares them (ljit_inline.h, ljit_hash.h): each copy in its own exact place
local src = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
local keys = {}
for turn = 1, 3 do
  for l = 0, 45 do
    local s = src:sub(1 + turn, l + turn)
    assert(#s == l)
    local a = s .. "|" .. s                          -- OP_CONCAT
    local b = table.concat({s, s, s}, s)             -- a buffer
    local c = s:rep(3, "<>") .. s:rep(2)
    local d = string.format("[%s]%d", s, l)
    local e = s:gsub("[aeiou]", "%0%0") .. s:gsub("^", s)
    local f = load("return '" .. s .. "'", "=" .. s)()
    assert(f == s and a:sub(-l - 1) == "|" .. s and b == s:rep(5))
    keys[s] = (keys[s] or 0) + l                     -- a new key, an old one
    keys[a] = b
    -- differ in one byte only: first, middle, last
    for _, i in ipairs{1, l // 2 + 1, l} do
      if i >= 1 and i <= l then
        local x = s:sub(1, i - 1) .. "#" .. s:sub(i + 1)
        assert(x ~= s and keys[x] == nil and #x == l)
        keys[x] = i; assert(keys[x] == i and keys[s] ~= nil); keys[x] = nil
      end
    end
    if l % 5 == turn then print(a, b, c, d, e) end
  end
end
local n = 0
for k, v in pairs(keys) do n = n + #k + #tostring(v) end
print(n)
