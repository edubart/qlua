-- '..' in loops and in small functions called there: all kinds of
-- numbers, empty, short and long strings, '__concat', errors, operands that change
-- late, results as keys, tables that need not be created
math.randomseed(tonumber(arg[1])); local R = math.random
local function pick (t) return t[R(#t)] end
local vals = {"1", "2.5", "-0.0", "1e15", "1e100", "1 << 62", "-7", "0/0", "1/0", "'a'", "''", "'10'", "('x'):rep(39)", "('y'):rep(41)", "'bcdefghi'", "('z'):rep(20)", "('u'):rep(119)", "('v'):rep(238)", "math.mininteger", "0.1"}
local bad = {"obj", "true", "{}", "nil", "print", "obj2"}
local function opnd () return pick{"a", "b", "i", "x", "s", "t[i % #t + 1]", "'-'", "','", "i % 5", "i * 0.5", "o.x", "o.s", pick(vals)} end
local function cat (n) local r = {}; for i = 1, n or R(2, 5) do r[i] = "(" .. opnd() .. ")" end; return table.concat(r, " .. ") end
local function fn (name) return ("local function %s (a, b, i, x, s, t, o) %s return %s end"):format(name, R(3) == 1 and "if i % 3 == 0 then return a end" or "", cat()) end
print("local function len (s) return (type(s) == 'string' or type(s) == 'number') and #tostring(s) or 3 end")
print("local obj = setmetatable({}, {__concat = function (a, b) return 'm' .. type(a) .. type(b) end})")
print("local obj2 = setmetatable({}, {__concat = function (a, b) return 7 end})")
print(fn("f")); print(fn("g"))
local function stat ()
  return pick{
    ("s = %s"):format(cat()), ("s = %s"):format(cat(2)), ("s = f(a, b, i, x, s, t, o)"), ("s = g(i, x, i, b, s, t, o)"),
    ("local k = %s; seen[k] = (seen[k] or 0) + 1"):format(cat()), "o = {x = i, s = 'p' .. i}", ("o = {x = %s, s = %s}"):format(opnd(), cat(2)),
    ("if %s == '1,2' then n = n + 1 end"):format(cat(3)), "x = x * 0.5 + i", "n = n + len(s)", ("a, b = b, %s"):format(opnd()),
    ("local p = {%s, y = %s}; n = n + len(p[1]); s = p.y"):format(cat(2), cat(2)),
  }
end
print("local function run (a, b, t, m, q, late)\n  local x, s, n, seen, o = 0.5, 'st', 0, {}, {x = 1, s = 'q'}\n  for i = 1, m do")
for _ = 1, R(2, 6) do print("    " .. stat()) end
print("    if len(s) > 300 then s = 'cut' end\n    if len(o.s) > 300 then o = {x = 2, s = 'cut'} end\n    if len(b) > 300 then b = 'cut' end\n    if i == q then " .. pick{"a = late", "t[1] = late", "o = {x = late, s = late}", "s = late"} .. " end")
print("  end\n  local c = 0; for k, v in pairs(seen) do c = c + len(k) * v end\n  return n, x, c, s, a, b\nend")
print(("local late = {%s, %s, %s}"):format(pick(vals), pick(bad), pick(vals)))
print([[
local function show (...) local r = {...}; for i = 1, select('#', ...) do local v = r[i]; r[i] = type(v) == 'table' and 'T' or type(v) == 'function' and 'F' or (tostring(v):gsub('^%-nan', 'nan'):gsub('^[^:]*:%d+: ', '')) end; print(table.concat(r, ' ')) end]])
print(("for k = 1, 30 do pcall(run, %s, %s, {%s, %s, %s}, 40, 0) end"):format(pick(vals), pick(vals), pick(vals), pick(vals), pick(vals)))
for _ = 1, 3 do for k = 1, 3 do print(("show(pcall(run, %s, %s, {%s, %s, %s}, 60, %d, late[%d]))"):format(pick(vals), pick(vals), pick(vals), pick(vals), pick(vals), R(60), k)) end end
