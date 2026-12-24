-- random loops that compare objects with '__lt', '__le' and '__eq' functions
-- of many shapes: fields that change type, replaced functions, yields, errors
-- and hooks in them, operands that are no such objects
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local p = {}
local function w(s) p[#p + 1] = s end
local function fld(o) return o .. pick{".k", ".k", ".n", "[1]"} end
local function cond(d)
  local r = R(12)
  if d > 0 and r <= 3 then return "(" .. cond(d - 1) .. pick{" and ", " or "} .. cond(d - 1) .. ")" end
  if r == 4 then return "not " .. cond(0) end
  if r == 5 then return "u > " .. fld(pick{"a", "b"}) end
  if r == 6 then return fld("a") .. " + " .. fld("b") .. pick{" < ", " == "} .. R(12) end
  if r == 7 then return "low(a, b)" end
  local op = pick{" < ", " <= ", " == ", " ~= ", " > "}
  local x, y = pick{"a", "b"}, "b"
  if R(6) == 1 then y = tostring(R(8)) else y = fld(y) end
  return "(" .. fld(x) .. op .. y .. ")"
end
local function body()
  local r, s = R(12), ""
  if R(8) == 1 then s = "tick(a) " end
  if R(10) == 1 then s = s .. "u = (u + 1) % 9 " end
  if r <= 6 then return s .. "return " .. cond(R(0, 2)) end
  if r <= 8 then return s .. "if " .. cond(1) .. " then return true end return " .. pick{"false", cond(0), "nil"} end
  if r == 9 then return s .. "local x, y = " .. fld("a") .. ", " .. fld("b") .. " return x < y or (x == y and " .. cond(0) .. ")" end
  if r == 10 then return s .. "return " .. fld("a") end
  if r == 11 then return s .. "return low(a, b)" end
  return s .. "local r = " .. cond(1) .. " return r"
end
local function fn() return "function (a, b) " .. body() .. " end" end
w "local u, cnt, h = 4, 0, 0"
w "local function low(a, b) return a.k < b.k end"
w(((R(2) == 1 and "local " or "") .. "function tick(a) cnt = cnt + 1 if cnt %% %d == 0 then %s end end"):format(R(20, 90), pick{
  "coroutine.yield(cnt)", "error('E' .. cnt)", "a.k = a.k + 0.5", "a.n = 1 - a.n",
  "debug.sethook(function () h = h + 1 if h % 9 == 0 then debug.sethook() end end, 'l')",
  "debug.sethook(function () h = h + 1 if h % 30 == 0 then debug.sethook() end end, '', 1)",
  "collectgarbage('step')"}))
local nc = R(2)
for c = 1, nc do
  w(("local M%d = {}"):format(c))
  for _, e in ipairs{"__lt", "__le", "__eq"} do if R(12) > 1 then w(("M%d.%s = %s"):format(c, e, fn())) end end
end
w(("local function new(i) return setmetatable({i * 7 %% 5, k = i * 5 %% 7, n = i %% 2}, %s) end"):format(
  nc == 2 and pick{"i % 2 == 0 and M1 or M2", "i % 9 == 0 and M1 or M2"} or "M1"))
w "local t = {} for i = 1, 20 do t[i] = new(i) end"
if R(8) == 1 then w(("t[%d] = %s"):format(R(20), pick{"3", "{}", "'s'", "io.stdout"})) end
w "local function run(n, x)\n  local s, i2 = 0, 1\n  for i = 1, n do"
w(("    local a, b = t[i %% 20 + 1], t[i * %d %% 20 + 1]"):format(pick{1, 3, 7}))
for _ = 1, R(2, 6) do
  local op, r = pick{" < ", " <= ", " == ", " ~= ", " > ", " >= "}, R(12)
  local x, y = pick{"a", "a", "b", "x", "new(i % 4)"}, pick{"b", "b", "a", "x"}
  local c = pick{"", "", "", "not "} .. "(" .. x .. op .. y .. ")"
  if r <= 5 then w(("    if %s then s = s + i else s = s * 2 %% 10007 end"):format(c))
  elseif r <= 7 then w(("    local m = %s s = s + (m and 1 or 3)"):format(c))
  elseif r == 8 then w(("    if %s and %s then s = s + 5 end"):format(c, "a" .. pick{" < ", " == "} .. "b"))
  elseif r == 9 then w(("    i2 = 0 while %s and i2 < 4 do i2 = i2 + 1 s = s + 1 end"):format(c))
  elseif r == 10 then w(("    i2 = 0 repeat i2 = i2 + 1 s = s + 1 if i2 > 5 then break end until %s"):format(c))
  elseif r == 11 then w(("    if i %% %d == 0 then a.k = %s end"):format(R(30, 90), pick{"b.k", "a.k + 1", "a.k + 0.25", "nil", "'z'"}))
  else w(("    if i == %d then M%d.%s = %s end"):format(R(200), R(nc), pick{"__lt", "__le", "__eq"}, pick{fn(), fn(), "nil"})) end
end
w "  end\n  return s\nend"
w "local function go(n, x)\n  local co = coroutine.create(run)\n  local r = {coroutine.resume(co, n, x)}"
w "  while coroutine.status(co) ~= 'dead' do r[#r + 1] = select(2, coroutine.resume(co)) end"
w "  for i = 1, #r do r[i] = tostring(r[i]) end\n  debug.sethook() print(#r, r[1], r[2], r[#r], cnt, h, u)\nend"
for _ = 1, 6 do w(("go(%d, t[%d])"):format(R(20, 250), R(20))) end
print(table.concat(p, "\n"))
