-- random loops that call tables with '__call' functions of many shapes: with
-- '...', tail calls, other counts of arguments and results, constructors,
-- yields, errors, hooks and changes of the function in them
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local p = {}
local function w(s) p[#p + 1] = s end
local NO = R(2, 4)
local V = {"a", "b", "i", "s", "1", "2.5", "x", "K"}
local function ex(d)
  local r = R(10)
  if d > 0 and r <= 3 then return "(" .. ex(d - 1) .. pick{" + ", " - ", " * "} .. ex(d - 1) .. ") % 1009" end
  if d > 0 and r == 4 then return "num(O" .. R(NO) .. "(" .. ex(d - 1) .. pick{"", ", b", ", 1, 2"} .. "))" end
  return pick(V)
end
local function call(d)
  local n, t = R(0, 3), {}
  for i = 1, n do t[i] = ex(d) end
  if R(6) == 1 then t[n + 1] = "O" .. R(NO) .. "(" .. ex(0) .. ")" end
  return pick{"O", "O", "O", "H.o", "H:m"} .. R(NO) .. "(" .. table.concat(t, ", ") .. ")"
end
local function body(k)
  local r, s = R(16), ""
  if R(3) == 1 then s = "tick(self) " end
  if R(4) == 1 then s = s .. "self.k = (self.k + 1) % 50 " end
  if R(9) == 1 then s = s .. "K = (K + 1) % 9 " end
  if R(9) == 1 then s = s .. "a, b = b, a " end
  if r <= 3 then return "(self, a, b) " .. s .. "return " .. ex(1) end
  if r == 4 then return "(self, a, b) " .. s .. "return b, " .. ex(1) end
  if r == 5 then return "(self, ...) local a, b = ... " .. s .. "return ..." end
  if r == 6 then return "(self, a, ...) local b = 1 " .. s .. "return select('#', ...), a" end
  if r == 7 then return "(self, a, b) " .. s .. "if num(a) > " .. R(60) .. " then return " .. ex(0) .. " end return self.k" end
  if r == 8 then return "(self, a) local b " .. s end
  if r == 9 then return "(self, a, b, c, d) " .. s .. "return d or c or b or a" end
  if r <= 11 then return "(self, a, b) " .. s .. "return setmetatable({k = num(a), y = num(b)}, C)" end
  if r == 12 and k > 1 then return "(self, a, b) " .. s .. "return O" .. R(k - 1) .. "(a, b)" end
  if r == 13 and k > 1 then return "(self, ...) local a, b = 1, 2 " .. s .. "return O" .. R(k - 1) .. "(...)" end
  if r == 14 then return "(self, a, b) " .. s .. "local f = function () return a end return f(), b" end
  if r == 15 then return "(self, a, b) " .. s .. "self = b return self, a" end
  return "(self, a, b) " .. s .. "return self.k + num(a)"
end
w "local C = {k = 5} C.__index = C"
w "C.__add = function (a, b) return (type(a) == 'table' and a.k or 1) + (type(b) == 'table' and b.k or 1) end"
w "local K, cnt, h, H = 3, 0, 0, {}"
w "local function num(v) if type(v) == 'number' and v == v then return v elseif type(v) == 'table' then return v.k or 4 end return 0 end"
w "local function str(v) if type(v) == 'table' then return 'T' .. tostring(rawget(v, 'k')) .. tostring(rawget(v, 'y')) elseif type(v) == 'function' then return 'f' end return tostring(v) end"
w(((R(2) == 1 and "local " or "") .. "function tick(o) cnt = cnt + 1 if cnt %% %d == 0 then %s end end"):format(R(20, 120), pick{
  "coroutine.yield(cnt)", "error('E' .. cnt)", "o.k = o.k + 0.5", "o.k = 'q'", "h = h + #debug.traceback()",
  "h = h + debug.getinfo(2, 't').extraargs + (debug.getinfo(2, 't').istailcall and 10 or 0)",
  "debug.sethook(function () h = h + 1 if h % 9 == 0 then debug.sethook() end end, 'l')",
  "debug.sethook(function (e) h = h + #e if h % 7 == 0 then debug.sethook() end end, 'cr')",
  "collectgarbage('step')", "getmetatable(o).__call = function (o, a) return a end"}))
for k = 1, NO do
  w(("local O%d = setmetatable({k = %d}, {__call = function %s end}) H.o%d = O%d H.m%d = O%d"):format(k, R(9), body(k), k, k, k, k))
end
w "local function run(n, x)\n  local s, a, b = 0, 1, 2\n  for i = 1, n do"
for _ = 1, R(2, 6) do
  local r = R(9)
  if r <= 3 then w("    a = " .. call(1) .. " s = (s * 3 + num(a)) % 1000003")
  elseif r == 4 then w("    a, b = " .. call(1) .. " s = (s + num(b)) % 1000003")
  elseif r == 5 then w("    " .. call(1))
  elseif r == 6 then w("    s = (s + num(max(1, num(" .. call(0) .. ")))) % 1000003")
  elseif r == 7 then w("    local t = {" .. call(0) .. "} s = s + #t")
  elseif r == 8 then w(("    if i %% %d == 0 then O%d.k = %s end"):format(R(20, 90), R(NO), pick{"1.5", "2", "i"}))
  else w("    local f = function () return b end s = (s + num(f())) % 1000003") end
end
w "  end\n  return s, a, b\nend"
table.insert(p, 1, "local max = math.max")
w "local function go(n, x)\n  local co = coroutine.create(run)\n  local r, m = table.pack(coroutine.resume(co, n, x)), 0"
w "  while coroutine.status(co) ~= 'dead' do m = m + 1 r = table.pack(coroutine.resume(co)) end"
w "  debug.sethook() print(m, str(r[1]), str(r[2]), str(r[3]), str(r[4]), cnt, h, K)\nend"
for _ = 1, 6 do w(("go(%d, %s)"):format(R(20, 250), pick{"1", "2.5", "nil", "'x'"})) end
print(table.concat(p, "\n"))
