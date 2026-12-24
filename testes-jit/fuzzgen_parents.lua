-- lookups through long chains of parents, with cycles, that change in the loop,
-- also from hooks (depth 1999 to 2001: stock's limit may differ by its count)
math.randomseed(tonumber(arg[1])); local R=math.random
local function pick(t) return t[R(#t)] end
local d = pick{1, 2, 3, 5, 20, 98, 99, 100, 101, 102, 150, 2100}
print(("local D = %d"):format(d))
print([[
local mk = function (d) local base = {a = 1, b = 2.5, [1] = 10, [100] = 7, [true] = 3}; local t = base
  for i = 1, d do t = setmetatable({}, {__index = t}) end; return t, base end
local o, base = mk(D)
local p = setmetatable({a = 4, [1] = 1}, {__index = o})
local ks = {]] .. pick{"'a', 'b', 'a'", "1, 100, 1", "'a', 1, true", "'zz', 'a', 5", "1.0, 100.0, 1", "'a', 'a', 'a'"} .. [[}
local mid = o; for i = 1, D // 2 do mid = getmetatable(mid).__index end]])
print("local function run (t, n, q)\n  local x, m = 0, 0\n  for i = 1, n do\n    local k = ks[i % 3 + 1]")
for _ = 1, R(3) do print("    " .. pick{"local v = t[k]; if v then x = x + v else m = m + 1 end", "x = x + (t[k] or 0)", "x = x + (o[k] or 1)",
  "local v = p[k]; x = x + (v or 0.5)", "if t[k] then m = m + 1 end", "t.w = (t[k] or 0) + 1", "x = x + (t[ks[2]] or 0)"}) end
if R(2) == 1 then print("    if i == q then pcall(change) end") end
if R(3) == 1 then print("    if i == q then change() end") end
print("  end\n  return x, m\nend")
print("function change () " .. pick{
 "getmetatable(o).__index = o", "getmetatable(o).__index = p", "base.a = nil", "base.a = 'q'", "setmetatable(base, {__index = o})",
 "setmetatable(base, {__index = function (t, k) return 9 end})", "getmetatable(mid or o).__index = nil", "if getmetatable(mid) then getmetatable(mid).__index = function (t, k) return k == 'a' and 5 or 6 end end",
 "mid.a = 50", "rawset(mid, 1, 60)", "setmetatable(base, {__index = 'str'})", "setmetatable(mid, nil)", "setmetatable(base, {__index = 5})", "base[true] = nil; base[1] = nil", "collectgarbage()",
 "debug.sethook(function () base.a = (base.a or 0) + 1 end, '', 100)", "debug.sethook(function () mid.a = 3 end, 'l')", "debug.sethook(function () getmetatable(o).__index = nil; debug.sethook() end, '', 7)", "debug.sethook(function () error('hk') end, '', 1000)"} .. " end")
print([[
local function show (...) debug.sethook(); local r = {...}; for i = 1, select('#', ...) do r[i] = math.type(r[i]) == 'float' and ("%.10g"):format(r[i]) or (tostring(r[i]):gsub("^.-:%d+: ", "")) end; print(table.concat(r, " ")) end
for i = 1, 60 do pcall(run, o, 40) end
show(pcall(run, o, 40))
for i = 1, 20 do pcall(run, p, 40) end
show(pcall(run, p, 40))
local co = coroutine.wrap(function () return pcall(run, o, 60, 30) end); show(co())
show(pcall(run, o, 40)); show(pcall(run, p, 60, 20)); show(pcall(run, o, 90, 50)); show(rawget(base, 'a'), rawget(mid, 'a'), rawget(mid, 1))]])
