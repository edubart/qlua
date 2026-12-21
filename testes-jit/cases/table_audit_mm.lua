-- M12 table audit: error messages naming variables for every table op on
-- values of every type; yields inside __index/__newindex/__len from every
-- table op; count and line hooks writing the tables a loop reads; errors
-- in metamethods; '__index'/'__newindex' chains too long.
do
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, " ") end
-- yields inside metamethods of every table op
local mt = {
  __index = function(t, k) local r = coroutine.yield("idx:" .. tostring(k)); return r end,
  __newindex = function(t, k, v) coroutine.yield("nidx:" .. tostring(k)); rawset(t, k, v) end,
  __len = function(t) return coroutine.yield("len") end,
}
local function work(n)
  local o = setmetatable({}, mt)
  local s = 0
  for i = 1, n do
    local a = o.x           -- GETFIELD
    local b = o[i]          -- GETTABLE int
    local c = o[3]          -- GETI
    local d = o["k" .. i]   -- GETTABLE str
    o.y = i                 -- SETFIELD new key -> __newindex
    o[100 + i] = i          -- SETTABLE
    local e = #o            -- LEN
    s = s + (a or 0) + (b or 0) + (c or 0) + (d or 0) + (e or 0)
    o.y = nil; o[100 + i] = nil
    rawset(o, "y", nil)
  end
  return s
end
for rep = 1, 3 do
  local co = coroutine.wrap(work)
  local r = co(20); local k = 0
  while type(r) == "string" do k = k + 1; P(r); r = co(k) end
  P("res", r)
end
-- SELF with yielding __index
local cls = setmetatable({}, {__index = function(t, k) coroutine.yield(k); return function(self, x) return x * 2 end end})
cls.__index = cls
local function selfw()
  local o = setmetatable({}, cls)
  local s = 0
  for i = 1, 10 do s = s + o:dbl(i) end
  return s
end
for rep = 1, 3 do
  local co = coroutine.wrap(selfw); local r = co(); local n = 0
  while type(r) == "string" do n = n + 1; r = co() end
  P("self", n, r)
end
-- hooks during table ops
local cnt = 0
local tt = {x = 1, 1, 2, 3}
local function hk() cnt = cnt + 1; tt.x = cnt; tt[2] = cnt end
local function loop()
  local s = 0
  for i = 1, 300 do s = s + tt.x + tt[2] + #tt; tt[3] = i end
  return s
end
for rep = 1, 3 do
  debug.sethook(hk, "", 7); local r = loop(); debug.sethook()
  P("hook", r, cnt)
  debug.sethook(hk, "l"); r = loop(); debug.sethook()
  P("hookl", r, cnt)
end
-- error in metamethods: tracebacks
local bad = setmetatable({}, {__index = function(t, k) error("boom " .. k) end, __newindex = function(t, k) error({k}) end})
local function g1() return bad.zzz end
local function g2() bad.qq = 1 end
local function g3() return bad:meth() end
for rep = 1, 3 do
  P(pcall(g1)); P(select(2, pcall(g2))[1]); P(pcall(g3))
  P(xpcall(g1, debug.traceback))
end
-- __index chains long (loop detection)
local loopmt = {}
loopmt.__index = setmetatable({}, loopmt)
local function chain() return setmetatable({}, loopmt).foo end
for rep = 1, 3 do P(pcall(chain)) end
local function nw(t) t.foo = 1 end
local loopn = {}
loopn.__newindex = setmetatable({}, loopn)
for rep = 1, 3 do P(pcall(nw, setmetatable({}, loopn))) end
for i = 1, #out do print(out[i]) end
end
-- error messages with variable names
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, " ") end
local up = nil
local function f1(a) return a.x end
local function f2(a) return a[1] end
local function f3(a, k) return a[k] end
local function f4(a) a.x = 1 end
local function f5(a) a[1] = 1 end
local function f6(a, k) a[k] = 1 end
local function f7() return up.x end
local function f8() up.x = 1 end
local function f9(a) return a.b.c end
local function f10(a) return a:m() end
local function f11() return undefinedglobal.x end
local function f12() undefinedglobal.x = 1 end
local function f13(a) return #a end
local function f14(a) return a.x.y.z end
local function f15(a) local t = {} ; return t.q.r end
local function f16(a) a[1][2] = 3 end
local function f17(a) return a[1][2] end
local function f18(a) return ("x"):nomethod() end
local function f19(a) local s = "abc"; return s.x.y end
local function f20(a) return a[a] end
local vals = {nil, 1, 2.5, "str", true, false, print, {}, setmetatable({}, {__index = 1}), setmetatable({}, {__newindex = "s"}), coroutine.create(print), {x = 1}, {b = {}}, {{}}}
for rep = 1, 3 do
  for _, f in ipairs({f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12, f13, f14, f15, f16, f17, f18, f19, f20}) do
    for j = 1, 14 do P(pcall(f, vals[j], vals[j])) end
  end
end
for i = 1, #out do print((out[i]:gsub("0x%x+", "ADDR"))) end
-- uncaught error traceback
local t = setmetatable({}, {__index = function(t, k) return nil + k end})
local function deep(o) return o.field end
deep(t)
