-- testes-jit/fuzzgen_pcall.lua SEED: loops that call small functions by 'pcall';
-- at some turns an operand is of another type, and its metamethods look around
-- (traceback, depth of C calls), raise errors, yield, set hooks or change values.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local out = {}
local function w (...) out[#out + 1] = table.concat({ ... }) .. "\n" end
w [[
local yield = coroutine.yield
local function show (v) return type(v) == "number" and ("%.10g"):format(v) or (tostring(v):gsub("0x%x+", "ADDR")) end
local function warm (...) return ... end
local depth
function depth (n) local ok, v = pcall(depth, n + 1) return ok and v or n end
local log, up, O, T, F = {}, 1, {x = 1, y = 2}, {1, 2, 3}, {}
local acts = {
  function () log[#log + 1] = debug.traceback("tb", 1) end,
  function () log[#log + 1] = depth(0) end,
  function () error("E" .. depth(0)) end,
  function () error({}) end,
  function () log[#log + 1] = tostring(yield(up)) end,
  function () yield(1) error("Y", 0) end,
  function () local c <close> = setmetatable({}, {__close = function (_, e) log[#log + 1] = show(e) end}) if coroutine.isyieldable() then yield(2) end error("C") end,
  function () local k = 0; debug.sethook(function (e, l) k = k + 1 log[#log + 1] = e .. show(l) if k > 30 then debug.sethook() end end, "crl") end,
  function () collectgarbage() end,
  function () O.x = 0.5 end,
  function () T[2] = 2.5 up = 1.5 end,
  function () F.f = function (...) return select("#", ...), 3 end end,
}
local cur = 1
local M = {}
local function act (a, b) acts[cur]() return type(b) == "number" and b or type(a) == "number" and a or 7 end
for _, e in ipairs {"add", "sub", "mul", "unm"} do M["__" .. e] = act end
M.__lt = function (a, b) act(a, b) return true end; M.__le = M.__lt
M.__index = function (t, k) return act(t, k) end
local X = setmetatable({}, M)
local IX = setmetatable({}, {__index = function (_, k) return k + 1 end, __sub = function (a, b) return b * 2 end})
local OB = {}; OB.__index = OB
function OB.get (o, d) return o.x + d end
OB.__add = function (o, d) return o.x + d end
setmetatable(O, OB)
]]
local NF = R(2, 5)
local function atom () return pick { "a", "a", "b", "s", "up", "O.x", "T[1]", "T[2]", "2", "0.5" } end
local function num (d, f)
  local k = R(12)
  if d > 1 or k <= 3 then return atom() end
  if k == 4 then return "O:get(" .. num(d + 1, f) .. ")"
  elseif k == 5 then return "IX[" .. atom() .. "]"
  elseif k == 6 then return "(IX - " .. atom() .. ")"
  elseif k == 7 then return "(O + " .. atom() .. ")"
  elseif k <= 9 and f > 1 then return "(f" .. R(f - 1) .. "(" .. atom() .. ", " .. num(d + 1, f) .. "))"
  elseif k == 10 then return pick { "math.abs", "math.floor", "-" } .. "(" .. atom() .. ")" end
  return "(" .. num(d + 1, f) .. pick { " + ", " - ", " * " } .. num(d + 1, f) .. ")"
end
local function stat (f)
  local k = R(8)
  if k <= 3 then return "  s = " .. num(0, f)
  elseif k == 4 then return "  if " .. atom() .. pick { " < ", " <= " } .. atom() .. " then s = " .. num(1, f) .. " else b = " .. num(1, f) .. " end"
  elseif k == 5 then return "  for k = 1, " .. R(3) .. " do s = s + " .. atom() .. " end"
  elseif k == 6 then return "  if " .. pick { "a", "b" } .. " == " .. R(150, 390) .. " then error(" .. pick { "'e'", "a", "{}", "'e', 2" } .. ") end"
  elseif k == 7 then return "  O." .. pick { "x", "y" } .. " = " .. pick { "1", "a - a", "2" }
  else return "  b = " .. num(1, f) end
end
for f = 1, NF do
  if R(6) == 1 then
    w("local function f", f, " (...) local a, b = ... b = b or 1 local s = select('#', ...) return s + a", pick { ", b", "", ", ..." }, " end")
  else
    w("local function f", f, " (a, b)\n  b = b or 1 local s = 0")
    for _ = 1, R(0, 3) do w(stat(f)) end
    local p = R(f > 1 and f - 1 or 1)
    w("  return ", pick(f == 1 and { "s", "s, a", "s + b, a, b", "nil, s", "" } or
      { "s, b", "s", "a, s", "f" .. p .. "(a, s)", "f" .. p .. "(s, b)", "f" .. p .. "(b, f" .. R(f - 1) .. "(a, s))", "F.f(a, s)", "F.f(b, f" .. p .. "(a))" }), "\nend")
  end
end
w("F.f = f1")
w "local function test (n, x1, x2, x3)\n  local s, m, up1 = 0, 0, 0"
w "  for i = 1, n do"
w("    local a, b = i, i + ", pick { "1", "0.5" })
w("    if i == x1 then a = X elseif i == x2 then b = ", pick { "X", "'7'", "{}", "nil" }, " elseif i == x3 then ",
  pick { "a = 0.5", "F.f = warm", "T[1] = X", "O.x = X", "O.x = nil", "up = X", "a = nil", "a = '5'" }, " elseif i == x3 + 3 then O.x = 1 up = 1 T[1] = 1 end")
for _ = 1, R(2) do
  local f, k = pick { "f" .. NF, "f" .. NF, "f" .. R(NF), "F.f" }, R(5)
  local args = pick { "a, b", "a, b", "a", "b, a", "a, b, 1" }
  if k == 1 then w("    if pcall(", f, ", ", args, ") then s = s + i else s = s - 1 end")
  elseif k == 2 then w("    pcall(", f, ", ", args, ") s = s + i")
  elseif k == 3 then w("    do local ok, v, x, y = pcall(", f, ", ", args, ") if ok then m = v else s = s + 1 end if x == y then s = s + i end end")
  elseif k == 4 then w("    do local ok, v = pcall(function (x, y) up1 = up1 + 1 return x + y, i end, a, b) if ok then s = s + i else m = v end end")
  else w("    do local ok, v = pcall(", f, ", ", args, ") if ok then s = s + i * 2 end m = v end") end
end
w [[
  end
  return s, m, up1
end
local function reset () O.x = 1 O.y = 2 T[1] = 1 T[2] = 2 up = 1 F.f = f1 debug.sethook() warm(warm(warm(warm(warm(1))))) end
local function report (...)
  debug.sethook()
  local t = table.pack(...)
  for i = 1, t.n do t[i] = show(t[i]) end
  print(table.concat(t, " ", 1, t.n), #log, (table.concat(log, ";", 1, math.min(#log, 40)):gsub("0x%x+", "ADDR")), depth(0))
  log = {} reset()
end
]]
w("for r = 1, 5 do\n  local x1, x2, x3 = r * ", R(40, 90), ", r * ", R(40, 90), " + 1, ", R(150, 390))
w("  cur = (r * ", R(3), " + ", R(12), ") % #acts + 1")
w [[
  report(pcall(test, 300, 0, 0, 0))
  report(pcall(test, 400, x1, x2, x3))
  local k, co = 0, coroutine.create(test)
  local x = table.pack(coroutine.resume(co, 400, x1, x2, x3))
  while coroutine.status(co) == "suspended" and k < 900 do k = k + 1; x = table.pack(coroutine.resume(co, k)) end
  report(k, table.unpack(x, 1, x.n))
end]]
io.write(table.concat(out))
