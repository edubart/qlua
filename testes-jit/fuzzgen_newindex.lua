-- '__newindex' and '__index' functions, tail calls in them, yields, and
-- calls that end in a call ('return f(g(x))')
local _, R, pick, w, finish = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local function p(...) w(string.format(...)) end
p("local cnt, floor, S, unpack = 0, math.floor, setmetatable({}, {__mode = 'k'}), table.unpack")
p("local function id(x) return x end local function two(x) return x, x end local function none() end")
p("local function add(a, b) return (a or 0) + (b or 1) end")
p("local function f1(x) return id(add(x, %s)) end", pick{"1","2.5","'3'"})
p("local function f2(x) return add(two(x)) end")
p("local function f3(x) return id(%s(x)) end", pick{"floor","f1","none","two","tostring","type"})
p("local function f4(x, y) return add(x, id(y)) end")
p("local function f5(x) if x %% 5 == 0 then return id(none()) end return f1(f1(x)) end")
p("local function sset(t, k, v) local s = S[t] if not s then s = {} S[t] = s end s[k] = v end")
p("local function sget(t, k) local s = S[t] return s and s[k] end")
local function sbody() return pick{"rawset(t, k, v)","return rawset(t, k, v)","sset(t, k, v)","return sset(t, k, v)","t.shadow[k] = v","cnt = cnt + 1 rawset(t, k, v)",
  "if v == 7 then error('seven') end t.shadow[k] = v","if type(v) == 'number' then t.shadow[k] = v + 1 end","local s = t.shadow s[k] = v s.n = (s.n or 0) + 1","if y and v == 9 then y(v) end t.shadow[k] = v",
  "v = f1(v) t.shadow[k] = v","t.shadow[k], cnt = v, cnt + #k","return add(1, 2)", "k = k .. 'z' t.shadow[k] = v"} end
local function gbody() return pick{"return t.shadow[k]","return sget(t, k)","return id(t.shadow[k])","return 5","cnt = cnt + 1 return add(cnt, 1)","return f1(t.shadow[k] or 1)","if y and k == 'b' then y(k) end return 3","return rawget(t, k)","return two(k)","return none()","return #k"} end
p("local y")
local par = pick{"t, k, v","t, k, v","t, k, v, w","..."}
p("local M = {}")
for i = 1, 3 do
  local q = R()
  local pr = pick{"t, k, v","t, k, v","t, k, v, w","..."}
  p("M[%d] = {__newindex = %s, __index = %s}", i,
    q < 0.8 and ("function(%s) %s %s end"):format(pr, pr == "..." and "local t, k, v = ..." or "", sbody()) or pick{"{}","S","rawset"},
    R() < 0.75 and ("function(t, k) %s end"):format(gbody()) or pick{"nil","{a = 1}","sget"})
end
p("local function mk(i, m) return setmetatable({shadow = {}, x = i}, M[m]) end")
local function val() return pick{"i","i + 0.5","s","1","nil","'str'","7","9","true","2.5","f1(i)","o.a","v"} end
local ks = {"a","b","c","x"}
for f = 1, 2 do
  p("local function run%d(n, O) local s, v, u, w, o = 0, 1 o = O[1]", f)
  p("  for i = 1, n do")
  if R() < 0.4 then p("    o = O[i %% #O + 1]") end
  for _ = 1, R(1,4) do local q, k = R(), pick(ks)
    if q < 0.4 then p("    o.%s = %s", k, val())
    elseif q < 0.5 then p("    v = o.%s", k)
    elseif q < 0.58 then p("    o.%s = nil", k)
    elseif q < 0.75 then p("    s = s + (tonumber((%s(i))) or 1)", pick{"f1","f2","f3","f4","f5"})
    elseif q < 0.8 then p("    u, w = f4(i, s), f3(i)")
    elseif q < 0.85 then p("    o['%s' .. i %% 3] = %s", k, val())
    elseif q < 0.9 then p("    o[i %% 4] = %s", val())
    elseif q < 0.95 then p("    if i %% %d == 0 then rawset(o, '%s', nil) end", R(2,6), k)
    else p("    if i == %d then %s end", R(2,40), pick{"M["..R(3).."].__newindex = "..pick{"nil","rawset","function(t, k, v) t.shadow[k] = -1 end","{}"}, "setmetatable(o, M["..R(3).."])","setmetatable(o, nil)","id = function(x) return 3 end","M["..R(3).."].__index = nil","add = function() end"}) end
  end
  p("    s = s %% 1e6 end")
  p("  return s, v, u, w, cnt end")
end
p([[local function show(v) return type(v) == 'table' and 'T' or tostring(v) end
local function dump(o) local r = {} for _, t in ipairs{o, rawget(o, 'shadow') or {}, S[o] or {}} do local l = {} for k, v in pairs(t) do l[#l+1] = tostring(k)..'='..show(v) end table.sort(l) r[#r+1] = table.concat(l, ' ') end print(table.concat(r, ' | ')) end
local function pr(...) local t = {...} for i = 1, select('#', ...) do t[i] = show(t[i]) end print(table.concat(t, ' ')) end]])
p("for r = 1, 4 do for m = 1, 3 do local O = {mk(1, m), mk(2, %s), mk(3, m)}", pick{"m","m % 3 + 1"})
p(" pr(pcall(run1, %d, O)) pr(pcall(run2, %d, O)) for i = 1, 3 do dump(O[i]) end", R(4,60), R(4,60))
p(" y = coroutine.yield local co = coroutine.wrap(function() return pcall(run1, 20, O) end) for i = 1, 40 do local a = {pcall(co)} pr(unpack(a, 1, 6)) if a[2] == true or not a[1] or a[2] == false then break end end y = nil end end")
finish()
