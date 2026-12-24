-- array reads/writes with float keys, typed fields, node-chain collisions
local keys = {"1", "2", "3", "1.0", "2.0", "-0.0", "0.0", "0", "(0/0)", "(1/0)", "2^53", "2^63",
  "-2^63", "math.mininteger", "math.maxinteger", "1.5", "4", "5", "100", "-1", "2^31", "2^32"}
local function run(src, ...)
  local f = assert(load(src))
  local out = {}
  for rep = 1, 4 do
    local t = {10, 20, 30, 40.5, x = 1, y = 2.5}
    local ok, r, c = pcall(f, t, ...)
    if not ok then r = tostring(r):gsub("^[^:]*:%d+: ", "") end
    local ks = {}
    for k, v in pairs(t) do ks[#ks + 1] = tostring(k) .. "=" .. tostring(v) end
    table.sort(ks)
    out[#out + 1] = tostring(ok) .. " " .. tostring(r) .. " " .. tostring(c) .. " {" .. table.concat(ks, ",") .. "}"
  end
  return table.concat(out, "|")
end
for _, k in ipairs(keys) do
  local kv = load("return " .. k)()
  for _, src in ipairs{
    "local t, k = ... local s = 0 for i = 1, 5 do local v = t[k] if v then s = s + v end end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do t[k] = i * 1.5 s = s + t[k] end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do t[k] = i s = s + t[1] end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do local j = k + 0.0 t[j] = i s = s + (t[j] or 0) end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do local j = k * 1 s = s + (t[j] or -1) end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do local j = k // 1 s = s + (t[j] or -1) end return s",
    "local t, k = ... local s = 0 for i = 1, 5 do t[i + k] = i end return s",
    "local t, k = ... local s = 0.0 for i = 1, 5 do t[i * 0.5 + k] = i s = s + (t[i] or 0) end return s",
    "local t, k = ... for i = 1, 5 do t.x = t.x + k t.y = t.y * 2 end return t.x, t.y",
  } do print(k, src:sub(30, 70), run(src, kv)) end
end
-- node chain collisions: many keys in the hash part, field access while
-- keys get removed (dead keys) and reinserted, rehash in the loop
local function mk()
  local t = {}
  for i = 1, 20 do t["k" .. i] = i end
  t.f = 1.5; t.g = 2
  return t
end
local function body(t, n)
  local s = 0.0
  for i = 1, n do
    s = s + t.f + t.g
    t.f = t.f + 1
    if i == 3 then t.k5 = nil; t.k6 = nil; collectgarbage() end
    if i == 5 then for j = 21, 60 do t["k" .. j] = j end end  -- rehash
    if i == 7 then t.g = nil; t.g = 3.5 end
    if i == 9 then t.f = "x" end
  end
  return s
end
for r = 1, 6 do local t = mk() print(pcall(body, t, r * 2), t.f, t.g) end
-- table shared with a coroutine that changes it mid-loop
local T = {1, 2, 3, f = 1.0}
local co = coroutine.wrap(function()
  while true do T.f = "s"; coroutine.yield(); T.f = 2.0; T[2] = nil; coroutine.yield(); T[2] = 7; T.f = 0.5; coroutine.yield() end
end)
local function shared(n)
  local s = 0
  for i = 1, n do
    s = s + (T[2] or 100) + T[1]
    if i % 4 == 0 then co() end
    s = s + (tonumber(T.f) or 1000)
  end
  return s
end
for r = 1, 8 do print(pcall(shared, r * 3)) end
-- metatables appearing mid-loop
local function mm(t, n)
  local s = 0
  for i = 1, n do
    s = s + (t[i] or 0)
    if i == 4 then setmetatable(t, {__index = function(_, k) return k * 10 end}) end
    if i == 6 then t[8] = nil end
  end
  return s
end
for r = 1, 4 do print(pcall(mm, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}, 10)) end
