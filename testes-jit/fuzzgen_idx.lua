-- testes-jit/fuzzgen_idx.lua SEED > prog.lua
-- '__index' and '__newindex' functions reached with keys in variables: proxies,
-- parent tables, defaults, caches that fill themselves, matrix views, read-only and counting
-- tables; keys that are integers (small, large, negative), floats, short and
-- long strings, booleans and nil; keys that get there or go away, tables with an
-- array, a hash or nothing, metatables and functions replaced in the loop,
-- yields, errors and hooks inside.
-- Run: testes-jit/fuzz.sh --gen idx --stock --seeds 1..2000
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function chance (p) return R(100) <= p end
local out = {}
local function w (s) out[#out + 1] = s end
w("-- fuzzgen_idx.lua seed " .. seed)
w[[
local cnt, co, sw, lim = 0, false, true, 1e9
local data = {5, 4, 3.5, "s", 1, 2, [10] = 7, [1000] = 8, a = 1, b = 2.5, c = "d", [-1] = 9}
local other = {x = 3, a = 4}
local long = ("k"):rep(50)
local set, get = rawset, rawget
local function show (v)
  local t = math.type(v)
  if t == "float" then return v ~= v and "nan" or ("%.12g"):format(v) .. "f" end
  return type(v) == "table" and "T" or type(v) == "function" and "F" or tostring(v)
end
local function num (v) return type(v) == "number" and v % 1000 or v and 1 or 0 end]]
local gets = {
  "return data[k]", "return num(k) * 2", "return k", "return 0", "cnt = cnt + 1; return cnt",
  "local v = num(k) + 1; t[k] = v; return v", "local v = num(k) + 1; set(t, k, v); return v",
  "if k == 'a' then return 5 end; return data[k] or other[k]", "return sw and data[k] or other[k]",
  "local d = get(t, 'data') or data; return d[k]", "if co and cnt % 9 == 2 then coroutine.yield(k) end; cnt = cnt + 1; return k",
  "if num(k) > 990 then error('key ' .. show(k), 0) end; return 1", "return", "local s = 0; for i = 1, num(k) % 4 do s = s + i end; return s",
  "if type(k) == 'number' then return get(t, 'a') end; return 2", "return other[k], 1", "k = k or 1; return k == 1 and 'one' or data[k]",
}
local sets = {
  "data[k] = v", "cnt = cnt + 1", "set(t, k, v)", "cnt = cnt + num(v)", "if v then other[num(k) % 7] = v end",
  "if co and cnt % 9 == 2 then coroutine.yield(k) end; cnt = cnt + 1", "if num(k) > 990 then error('set ' .. show(k), 0) end",
  "set(t, k, v); cnt = cnt + 1", "local d = get(t, 'data') or data; d[k] = v", "if k ~= nil then data[k] = v end",
}
for i = 1, 3 do
  w("local M" .. i .. " = {__index = " .. (chance(60) and "function (t, k) " .. pick(gets) .. " end," or
    pick{"data", "other", "setmetatable({e = 6, [7] = 1}, {__index = data})", "nil", "'str'", "false",
         "setmetatable({}, {__index = setmetatable({c = 1}, {__index = function (t, k) return num(k) end})})"} .. ","))
  w("  __newindex = " .. (chance(85) and "function (t, k, v) " .. pick(sets) .. " end" or pick{"nil", "data"}) .. "}")
  if chance(25) then w("M" .. i .. ".__call = print; M" .. i .. ".__len = function () return " .. R(9) .. " end; M" .. i .. ".q = 1") end
end
local function key (d)
  local r = R(16)
  if r <= 5 then return "i" end
  if r <= 7 then return "ks[i % #ks + 1]" end
  if r == 8 then return "i % " .. R(12) end
  if r == 9 then return "i + 0.0" end
  if r == 10 then return "-i" end
  if r == 11 then return pick{"i << 33", "i * 0.5", "i > 90", "long", "(i > 150 and nil or i)", "i // 1", "i & 3"} end
  if r == 12 then return "n - i" end
  if r == 13 then return "k" end
  if r == 14 then return "(i % 2 == 0 and 'a' or 'zz')" end
  if r == 15 then return "num(s)" end
  return "j"
end
local function stat (d)
  local r, t = R(15), pick{"p", "p", "q"}
  if r <= 5 then w("    s = s + num(" .. t .. "[" .. key() .. "])")
  elseif r == 6 then w("    s = " .. t .. "[" .. key() .. "]")
  elseif r <= 9 then w("    " .. t .. "[" .. key() .. "] = " .. pick{"i", "s", "1", "'x'", "nil", "i * 0.5", "p[k]", "true"})
  elseif r == 10 then w("    k = " .. t .. "[" .. key() .. "] or k")
  elseif r == 11 then w("    j = " .. pick{"i // 2", "j + 1", "p[j] and 1 or 3", "'b'", "ks[1]"})
  elseif r == 12 and d < 2 then
    w("    if " .. pick{"i % 3 == 0", "i > 100", "s == 0", "p[i]"} .. " then"); stat(d + 1)
    if chance(30) then w("    else"); stat(d + 1) end; w("    end")
  elseif r == 13 and d < 2 then w("    for j = 1, " .. R(5) .. " do"); stat(d + 1); w("    end")
  elseif r == 14 and chance(50) then w("    if i == " .. R(20, 180) .. " then " .. pick{"set(p, i + 1, 7)", "set(p, 'a', 8)", "set(p, 'a', nil)", "sw = false",
      "setmetatable(p, M3)", "M1.__index = M2.__index", "M1.__newindex = nil", "M2.__index = data", "M1.zz, M1.yy, M1.xx = 1, 2, 3",
      "data[i + 1] = nil", "debug.sethook(function () cnt = cnt + 1 end, 'c'); debug.sethook()", "set(p, i, i); set(p, i, nil)"} .. " end")
  elseif r == 15 then w("    s = num(s) + num(" .. t .. "[" .. t .. "[" .. key() .. "]])")
  end
end
for f = 1, 3 do
  w("local function f" .. f .. " (n, p, q, ks)"); w("  local s, k, j = 0, 1, 2"); w("  for i = 1, n do")
  for _ = 1, R(1, 4) do stat(0) end
  if chance(70) then w("    s = num(s)") end
  w("  end"); w("  return show(s), show(k), show(j), cnt"); w("end")
end
local function tab (m)
  return "setmetatable(" .. pick{"{}", "{}", "{x = 1}", "{1, 2, 3}", "{data = {1, 2, a = 3}}", "{[100] = 1, a = 2}", "{nil, nil, 3}"} .. ", " .. m .. ")"
end
w("local ks = {" .. pick{"'a', 'b', 'c', 'e'", "'a', 1, 'zz', 2.0", "'x', 'y'", "long, 'a'", "1, 2, 3", "'a', 'b', true, 3"} .. "}")
w("for u, f in ipairs{f1, f2, f3} do\n  for t = 1, 6 do")
w("    local a, b = " .. tab("M1") .. ", " .. tab(pick{"M2", "M1"}))
w("    if t == 5 then a = " .. tab("M2") .. " end")
w[[
    print(u, t, pcall(f, t == 6 and 700 or 200, a, b, ks))
    local n, s = 0, 0
    for k, v in next, a do n = n + 1; s = s + num(v) end
    print(n, show(s), get(a, 1), get(a, "a"), get(a, 5), cnt)
  end
  co = true
  local th = coroutine.wrap(function () return "end", pcall(f, 150, setmetatable({}, M1), setmetatable({}, M2), ks) end)
  for i = 1, 60 do local r = {th()}; print(show(r[1]), r[2], show(r[3]), show(r[4]), r[6]); if r[1] == "end" then break end end
  co = false
end]]
print(table.concat(out, "\n"))
