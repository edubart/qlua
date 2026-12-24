-- functions of 60 to 260 instructions without loops, inlined in loops: branches,
-- returns in the middle, tables, calls of small functions, types and
-- functions that change late, errors in the middle
math.randomseed(tonumber(arg[1])); local R = math.random
local function pick (t) return t[R(#t)] end
local vars = {"a", "b", "c", "d", "x", "y"}
local function v () return pick(vars) end
local function num () return pick{v(), v(), v(), "o.x", "o.y", "p.x", "t[1]", "t[i % 4 + 1]", "up", tostring(R(9)), R(9) .. ".5"} end
local function small () return pick{"half(%s)", "add(%s, 1)", "abs(%s)", "floor(%s)", "max(%s, 2)", "o:get(%s)"}:format(num()) end
local function ex () return ("%s %s %s"):format(R(4) == 1 and small() or num(), pick{"+", "-", "*", "+", "-", "*", "/", "%"}, num()) end
local depth = 0
local function stat ()
  local k = R(depth < 2 and 14 or 9)
  if k <= 4 then return ("%s = (%s) %% 1009"):format(v(), ex())
  elseif k == 5 then return ("%s.%s = (%s) %% 997"):format(pick{"o", "p"}, pick{"x", "y", "z"}, ex())
  elseif k == 6 then return ("t[%s] = (%s) %% 991"):format(pick{"1", "2", "i % 4 + 1"}, ex())
  elseif k == 7 then return ("up = (%s) %% 983"):format(ex())
  elseif k == 8 then return pick{"local q = {x = a, y = b}; c = q.x; d = q.y", "o = {x = a, y = b, z = 1, get = o.get}", "a, b = b, a", "p.w = (p.w or 0) + 1", "x = -y"}
  elseif k == 9 then return ("%s = %s"):format(v(), num()) end
  depth = depth + 1
  local s = {("if %s %s %s then"):format(num(), pick{"<", "<=", "==", "~=", ">"}, num())}
  for _ = 1, R(4) do s[#s + 1] = stat() end
  if R(5) == 1 then s[#s + 1] = ("do return %s end"):format(pick{"a, b", "x", "o.x, up, y", ""})
  elseif R(2) == 1 then s[#s + 1] = "else"; for _ = 1, R(3) do s[#s + 1] = stat() end end
  s[#s + 1] = "end"; depth = depth - 1
  return table.concat(s, " ")
end
local function long (name, n)
  local s = {("local function %s (o, p, t, i, a, b)\n  local c, d, x, y = 1, 2.5, a, b"):format(name)}
  for _ = 1, n do s[#s + 1] = "  " .. stat() end
  s[#s + 1] = ("  return %s\nend"):format(pick{"a + b, c", "a, b, c, d", "x * y", "(o.x + p.y) % 101, c"})
  return table.concat(s, "\n")
end
print[[
local abs, floor, max = math.abs, math.floor, math.max
local up = 1
local function half (x) return x * 0.5 end
local function add (x, y) return x + y end
local function get (o, k) return o.x + k end]]
print(long("f", R(6, 22))); print(long("g", R(6, 22)))
print(("local h = f\nlocal function run (o, p, t, n, q)\n  local s, m = 0, 1\n  for i = 1, n do"))
if R(2) == 1 then print("    if i == q then pcall(change, o, p, t) end") end
print(pick{"    local a, b = f(o, p, t, i, m, s)", "    local a, b = h(o, p, t, i, s, i)", "    local a, b = f(o, p, t, i, i, 0.5); local c = g(p, o, t, i, 1, s); if c then m = c % 7 end"})
print("    s = (s + (a or 1) + (b or 2)) % 10007\n  end\n  return s, m, up\nend")
print("function change (o, p, t) " .. pick{"o.x = 'q'", "p.x = nil", "o.x = 7", "p.x = 0.25", "t[2] = nil", "h = g", "h = function () return 1 end", "up = 0.5", "up = '3'",
  "setmetatable(t, {__index = function () return 4 end}); t[1] = nil", "o.get = function (o, k) return k end", "collectgarbage()", "error('e')"} .. " end")
print[[
local function show (...) local r = {...}; for i = 1, select('#', ...) do r[i] = math.type(r[i]) == 'float' and ("%.10g"):format(r[i]) or tostring(r[i]) end; print(table.concat(r, " ")) end
local function P (x, y) return {x = x, y = y, z = 0, get = get} end
for k = 1, 30 do pcall(run, P(k, 2.5), P(1.5, k), {1, 2.5, 3, 4}, 40) end
show(pcall(run, P(3, 2.5), P(1.5, 4), {1, 2.5, 3, 4}, 60))
show(pcall(run, P(3, 2.5), P(1.5, 4), {1, 2.5, 3, 4}, 60, 30))
show(pcall(run, P(3.5, 2), P(2, 4.5), {1, 2, 3, 4.5}, 60))
show(xpcall(run, debug.traceback, P(3, 2.5), P(1.5), {1, 2.5, 3, 4}, 60))
local co = coroutine.wrap(function (...) return pcall(run, ...) end)
show(co(P(3, 2.5), P(1.5, 4), {1, 2.5, 3, 4}, 60, 20))
show(pcall(run, P(3, 2.5), P("4", 4), {1, 2.5, 3, 4}, 60)); show(up)]]
