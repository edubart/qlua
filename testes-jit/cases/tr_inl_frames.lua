-- regions: inlined callees seen from outside (metamethods, error handlers,
-- tracebacks): frames, lines, locals, argument counts; the callee replaced
-- in the middle of a loop; the depth of a stack overflow and of C calls.
local log = {}
local function P(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end log[#log+1] = table.concat(t, " ") end
local function frames(tag)
  local s = {tag}
  for lv = 3, 7 do
    local i = debug.getinfo(lv, "nSltufr")
    if not i then break end
    s[#s+1] = ("[%s %s %s:%s tail=%s p=%s va=%s ups=%s ft=%s nt=%s]"):format(i.what, i.namewhat, i.name, i.currentline, i.istailcall, i.nparams, i.isvararg, i.nups, i.ftransfer, i.ntransfer)
    for k = 1, 12 do local n, v = debug.getlocal(lv, k) if not n or n:sub(1,1)=="(" then break end s[#s+1] = n .. "=" .. (type(v)=="table" and "T" or type(v)=="function" and "F" or tostring(v)) end
  end
  P(table.concat(s, " "))
end
local mt = {}
mt.__add = function(a, b) frames("add") return 7 end
mt.__index = function(t, k) frames("index " .. k) return 3 end
mt.__lt = function() frames("lt") return true end
mt.__call = function(self, x) frames("call") return x end
local O = setmetatable({}, mt)
local function leaf(x, y) local z = x + y return z end
local function get(o, k) local q = 5 local r = o.fld return r + k + q end
local function mid(x, y) local w = leaf(x, y) return w * 2 end
local function cmp(a, b) if a < b then return 1 end return 2 end
local function f(n, y, o, lt)
  local s, k = 0, 1.5
  for i = 1, n do
    s = s + leaf(i, y); k = k + 0.5
    s = s + mid(i, y)
    s = s + get(o, i)
    s = s + cmp(i, lt)
    k = k * 1.5 - i
  end
  return s, k
end
local plain = {fld = 4}
for i = 1, 80 do f(20, 3, plain, 10) end
P(f(20, 3, plain, 10))
P(f(3, O, plain, 10)); P(f(3, 3, O, 10)); P(f(3, 3, plain, O))
P(xpcall(f, debug.traceback, 5, nil, plain, 10))
P(xpcall(f, debug.traceback, 5, "x", plain, 10))
P(xpcall(f, debug.traceback, 5, 2.5, nil, 10))
P(xpcall(f, debug.traceback, 5, 2.5, {fld="z"}, 10))
P(xpcall(f, debug.traceback, 5, 2.5, plain, "10"))
P(xpcall(f, function(m) frames("handler") return m end, 5, 1, plain, {}))
-- callee replaced in the middle of the loop
local g1 = function(x) return x + 1 end
local g2 = function(x) return x * 2.5 end
local cur = g1
local function swap(n, at, to)
  local s = 0
  for i = 1, n do
    s = s + cur(i)
    if i == at then cur = to end
    s = s + cur(s & 0xff)
  end
  return s
end
for i = 1, 100 do cur = g1 swap(30, 99, nil) end
P(pcall(swap, 30, 17, g1)); cur = g1
P(pcall(swap, 30, 17, O)); cur = g1
P(pcall(swap, 30, 17, nil)); cur = g1
P(pcall(swap, 30, 17, math.abs)); cur = g1
P(pcall(swap, 30, 17, g2)); cur = g1
P(xpcall(swap, debug.traceback, 30, 17, "str")); cur = g1
-- argument counts
local function va(x, y, z) if z then return x, y, z end return y end
local function args(n) local s, c = 0, 0
  for i = 1, n do
    local a, b, d = va(i); local e, g = va(i, i + 1, i + 2); local h = va(i, 2)
    s = s + (a == nil and 1 or 100) + (e or 0) + (g or 0) + h
    c = c + select("#", va(i, 3)) + select("#", va(i, 3, 4)) + select("#", (va(i, 3, 4)))
    va(i, i, i)
  end return s, c end
for i = 1, 60 do args(20) end P(args(33))
-- depth: the stack overflow comes at the same level
local depth
local function inner(d) return d + 1 end
local function rec(d) depth = d; local s = 0 for i = 1, 3 do s = inner(s) end return 1 + rec(d + 1) + s end
for i = 1, 1 do local ok, e = pcall(rec, 1) P(ok, depth, (tostring(e):gsub("\n.*", ""))) end
-- C stack
local function cs(d) depth = d; for i = 1, 3 do inner(i) end return pcall(string.gsub, "a", "a", function() cs(d + 1) end) end
pcall(cs, 1) P(depth)
print(table.concat(log, "\n"))
