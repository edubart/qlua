-- testes-jit/fuzzgen_hof.lua SEED: random programs of helper functions with
-- loops ('ipairs', 'pairs', counted) that take functions, called with
-- functions made at the call, kept from another turn, of another activation,
-- joined or closed: their upvalues are locals of the caller.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function w (...) out[#out + 1] = table.concat({ ... }) .. "\n" end
local VARS = { "a", "b", "c" }

local function num (d, vars)
  local k = R(8)
  if d > 2 or k <= 3 then return pick(vars) end
  if k == 4 then return pick { "1", "2", "0.5", "3", "-1", "1.5" } end
  if k == 5 then return "up" end
  return "(" .. num(d + 1, vars) .. pick { " + ", " - ", " * ", " + " } ..
         num(d + 1, vars) .. ")"
end
local function with (vars, ...)
  local t = table.move(vars, 1, #vars, 1, {})
  for _, v in ipairs { ... } do t[#t + 1] = v end
  return t
end
-- values stay small, integers or floats
local function set (v, vars) return v .. " = cut(" .. num(0, vars) .. ")" end

w [[
local up, kept, z = 1, {}, 7
local print_ = print
local function print (...)  -- (no addresses)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = tostring(t[i]):gsub("0x%x+", "ADDR")
  end
  print_(table.concat(t, " "))
end
local function other () return z end
local function fill ()  -- what dead slots of the stack hold
  local a, b, c, d, e, f, g, h = math.ceil, math.max, type, math.ceil, select, math.abs, assert, math.floor
end
local function cut (x)
  if x ~= x or x > 1e6 or x < -1e6 then return 1 end
  return x
end]]
-- the helpers
local NH = R(3, 5)
local kinds = {}
for h = 1, NH do
  local k = R(6)
  kinds[h] = k
  local ret = pick { "", "if s > 50 then return s, i end", "if i == 3 then return i end",
                     "if v == nil then break end" }
  local use = pick { "s = cut(s + f(v, i))", "s = cut(s + f(v))", "f(v, i)", "if i % 2 == 0 then s = cut(s - f(i, v)) end",
                     "local r = f(v, i); if r and r > s then s = r end" }
  local loop = k <= 3 and "for i, v in ipairs(t) do" or k == 4 and "for i, v in pairs(t) do" or
               "for i = 1, #t do local v = t[i]"
  w("local function h", h, " (t, f)")
  w("  local s = ", pick { "0", "0.5", "up" })
  w("  ", loop)
  w("    ", use); w("    ", ret); w("  end")
  w("  ", pick { "return s", "return s, #t", "up = cut(up + s); return s", "return s" })
  w("end")
end
w [[
local lists = { { 1, 2, 3 }, { 4.5, 2 }, {}, { 7, 8, 9, 10.5, 11 }, { -1, 3, nil, 5 },
  setmetatable({}, { __index = function (_, i) if i < 4 then return i * 2 end end }) }]]
if R(4) == 1 then w('lists[#lists + 1] = { 1, "2", 3 }') end
if R(8) == 1 then w('lists[#lists + 1] = { 1, {}, 3 }') end

local function fn (vars, d)
  local inner = with(vars, "x", "y")
  local t = { "function (x, y) y = y or 1; " }
  for _ = 1, R(0, 2) do t[#t + 1] = set(pick(vars), inner) .. "; " end
  if R(5) == 1 then t[#t + 1] = "up = cut(" .. num(0, inner) .. "); " end
  if d < 2 and R(4) == 1 then
    t[#t + 1] = pick(vars) .. " = h" .. R(NH) .. "(lists[" .. R(4) .. "], " .. fn(inner, d + 1) .. "); "
  end
  if R(25) == 1 then t[#t + 1] = "if a == 3 then error('e' .. x) end; " end
  if R(20) == 1 then t[#t + 1] = "if co and i % 9 == 0 then coroutine.yield(x) end; " end
  if R(5) == 1 then
    t[#t + 1] = "local function r (n) if n < 1 then return " .. pick(inner) ..
      " end " .. (R(2) == 1 and "a = cut(a + n); " or "") .. "return (r(n - 1)) end; return r(4) end"
    return table.concat(t)
  end
  t[#t + 1] = "return " .. num(0, inner) .. " end"
  return table.concat(t)
end
w("local function body (n, co, deep)")
w("  local a, b, c = 1, ", pick { "2", "0.5" }, ", 3")
w("  local g = ", (fn({ "a", "b" }, 1):gsub("i %%", "n %%")))
w("  for i = 1, n do")
w("    local t, d = lists[i % #lists + 1], i % 5")
local vars = with(VARS, "d")
for _ = 1, R(2, 5) do
  local k = R(10)
  if R(4) == 1 then w("    fill()") end
  if k <= 4 then w("    ", pick(vars), " = h", R(NH), "(t, ", fn(vars, 0), ")")
  elseif k == 5 then
    w("    do local e = i; local f = ", fn(with(vars, "e"), 1))
    w("      ", set("a", with(vars, "e", "f(i, 2)")))
    if R(2) == 1 then w("      if i % ", R(20, 60), " == 0 then g = f end") end
    w("      kept[i % 3] = f end")
  elseif k == 6 then w("    if i % ", R(3, 30), " == 0 then b = h", R(NH), "(t, kept[i % 3] or g) end")
  elseif k == 7 then w("    c = cut((", fn(vars, 0), ")(i, b))")
  elseif k == 8 then w("    ", set(pick(vars), vars))
  elseif k == 9 then
    w("    do local f = ", fn(vars, 1), "; a = h", R(NH), "(t, f)")
    w("      local j = i == ", R(30, 90), " and debug.upvaluejoin or math.max")
    w("      if i == ", R(30, 90), " and debug.getupvalue(f, 1) and j ~= math.max then j(f, 1, other, 1) else math.max(i, 1) end")
    w("      b = cut(f(i, 1)) end")
  else w("    b = h", R(NH), "(t, g)") end
end
w("    if deep and i == n // 2 then c = cut((body or other)(1)) end")
w("    if i % 25 == 0 then print(i, a, b, c, d, up) end")
w("  end")
w("  return a, b, c, g(1, 2)")
w("end")
w [[
for r = 1, 3 do
  print(pcall(body, 60 + r * 30, false, r > 1))
  local co = coroutine.wrap(function () return "end", pcall(body, 100, true) end)
  for _ = 1, 40 do
    local t = table.pack(co())
    print(table.unpack(t, 1, t.n))
    if t[1] == "end" then break end
  end
  print(up, z)
end]]
io.write((table.concat(out):gsub("body or other", "co and other or body")))
