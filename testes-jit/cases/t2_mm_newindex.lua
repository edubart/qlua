-- decide: inlined: compiled
-- '__newindex' functions, inlined in regions and called without C in tier 1;
-- and '__index' functions that end in a tail call

local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    local v = t[i]
    t[i] = type(v) == "table" and "table" or type(v) == "function" and "function"
           or v ~= v and "nan" or (tostring(v):gsub("0x%x+", "PTR"))
  end
  return table.concat(t, " ")
end

-- a class with getters and setters
local function class ()
  local get = {area = function (t) return t._w * t._h end,
               w = function (t) return t._w end, h = function (t) return t._h end}
  local set = {w = function (t, v) t._w = v; t._n = t._n + 1 end,
               h = function (t, v) t._h = v; t._n = t._n + 1 end}
  local mt = {}
  mt.__index = function (t, k) local g = get[k]; if g then return g(t) end return rawget(t, "_" .. k) end
  mt.__newindex = function (t, k, v) local s = set[k]; if s then s(t, v) else rawset(t, k, v) end end
  return get, set, mt
end
local src = [[
local r, n, at, change = ...
local s, x = 0, 0.5
for i = 1, n do
  if i == at then change(r) end
  r.w = i % 10; r.h = r.w + x; s = s + r.area
end
return s, r._n]]
local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end

local other = function (t, k, v) rawset(t, "_n", v) end
local changes = {
  none = function () end,
  setter = function (r, get, set) set.w = function (t, v) t._w = -v end end,
  nosetter = function (r, get, set) set.w = nil end,         -- then 'rawset'
  getter = function (r, get, set) get.area = function (t) return 7 end end,
  cgetter = function (r, get, set) get.area = function (...) return select("#", ...) end end,
  func = function (r, get, set, mt) mt.__newindex = other end,
  table = function (r, get, set, mt) mt.__newindex = {} end,
  chain = function (r, get, set, mt)
    mt.__newindex = setmetatable({}, {__newindex = function (_, k, v) rawset(r, "_" .. k, v) end}) end,
  off = function (r, get, set, mt) mt.__newindex = nil end,
  cfunc = function (r, get, set, mt) mt.__newindex = rawset end,
  own = function (r) rawset(r, "w", 1) end,                  -- the key is there
  ownindex = function (r) rawset(r, "area", 1) end,
  nomt = function (r) setmetatable(r, nil) end,
  moved = function (r, get, set, mt) for i = 1, 20 do mt["x" .. i] = i end end,
  bad = function (r, get, set) set.h = 12 end,
  err = function (r, get, set) set.h = function (t, v) error("no " .. v) end end,
  gone = function (r, get, set, mt)
    setmetatable(r, {__index = mt.__index, __newindex = function (t, k) t._n = k end}) end,
}
local names = {}
for k in pairs(changes) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  for _, at in ipairs {0, 1, 60, 150} do
    local get, set, mt = class()
    local f = load(src, "=src")
    local function new () return setmetatable({_w = 1, _h = 2, _n = 0}, mt) end
    f(new(), 50, 0); f(new(), 50, 0)
    deep(9)
    local r = new()
    print(k, at, show(pcall(f, r, 200, at, function () changes[k](r, get, set, mt) end)))
    print("", show(pcall(f, r, 20, 0)))
  end
end

-- values of all kinds, constants among them; and fewer parameters
do
  local log
  local st = {k = 1, v = 2}
  local mt = {
    __newindex = function (t, k, v) log = v; st.k = k; st.v = v end,
    __index = function (t, k) if k == "k" then return st.k end return st.v end}
  local f = load([[
local o, x, y, z = ...
local a
for i = 1, 100 do
  o.int = 7; a = o.int; o.flt = 0.5; a = o.flt; o.str = "s"; o.yes = true
  o.no = nil; o.x = x; o.y = y; o.z = z; o.i = i; o.sum = i + 0.5
end
return o.k, o.v, o.sum, a]])
  for _, v in ipairs {{1, 2.5, "a"}, {{}, print, false}, {0/0, -0.0, math.mininteger}} do
    local o = setmetatable({}, mt)
    print("values", show(f(o, v[1], v[2], v[3])), show(log))
  end
end
for n, f in ipairs {function () N = N + 1 end, function (t) N = N + #t end,
                    function (t, k) K = k end, function (t, k, v, w) W = w; N = N + v end,
                    function (...) N = N + select("#", ...) end,
                    function (t, k, v) local a, b, c, d = v, v, v, v; N = N + a + b + c + d end} do
  N, K, W = 0, nil, 1
  local o = setmetatable({}, {__newindex = f})
  for i = 1, 100 do o.key = i end
  print("params", n, N, K, W)
end

-- a setter that sets another field, one of another object, and an upvalue
do
  local count, last = 0
  local B = {__newindex = function (t, k, v) count = count + 1; last = v end}
  local b = setmetatable({}, B)
  local A = {__newindex = function (t, k, v)
    if k == "first" then t.second = v + 1 else b.x = v; count = count + 0.5 end end}
  local a = setmetatable({}, A)
  local function run (n) for i = 1, n do a.first = i end return count, last end
  print("nested", run(100)); print("nested", run(100))
end

-- where the frames show: errors, tracebacks, 'debug.getinfo', locals
do
  local want = 0
  local function look (t, k, v)
    if v == want then
      local r = {}
      for l = 2, 5 do
        local i = debug.getinfo(l, "nSltu")
        if not i then break end
        r[#r + 1] = table.concat({i.name or "-", i.namewhat, i.currentline, tostring(i.istailcall), i.nparams}, "/")
      end
      local n, x = debug.getlocal(2, 3)
      print(table.concat(r, " "), n, x)
      print((debug.traceback("tb", 2):gsub("%s+%[C%].*", "")))
    end
  end
  local get = {p = function (t) look(t, "p", t._v) return t._v end}
  local mt = {__newindex = function (t, k, v) look(t, k, v); t._v = v end,
              __index = function (t, k) local g = get[k]; return g(t) end}
  local function run (n, w)
    local o, s = setmetatable({_v = 0}, mt), 0
    want = -1
    for i = 1, n do if i == w then want = w end o.p = i; s = s + o.p end
    return s
  end
  for i = 1, 3 do print(run(100, 0)) end
  print(run(100, 90)); print(run(100, 100))
end
do  -- (here all is inlined up to the error)
  local get = {p = function (t) return t._v + 1 end}
  local mt = {__newindex = function (t, k, v) t._v = v + 0; t._n = t._n .. "" end,
              __index = function (t, k) local g = get[k]; return g(t) end}
  local function run (n, at, what)
    local o, s = setmetatable({_v = 0, _n = 1}, mt), 0
    for i = 1, n do
      if i == at then if what == 1 then o._v = {} else o._n = {} end end
      if what == 2 then o.p = i end
      s = s + o.p
    end
    return s
  end
  for i = 1, 3 do run(100, 0, 1); run(100, 0, 2) end
  deep(9); print(xpcall(run, debug.traceback, 100, 90, 1))
  deep(9); print(xpcall(run, debug.traceback, 100, 90, 2))
end

-- yields in it, and a stack of them that is too deep
do
  local on
  local mt = {__newindex = function (t, k, v) if on and v % 50 == 0 then coroutine.yield(k, v) end t._v = v end,
              __index = function (t, k) return t._v end}
  local function run (n)
    local o, s = setmetatable({_v = 0}, mt), 0
    for i = 1, n do o.p = i; s = s + o.p end
    return s
  end
  print(run(100), run(100))
  on = true
  local co = coroutine.wrap(run)
  print("yield", co(200)); for i = 1, 4 do print("yield", co()) end
  local n = 0
  local rec = setmetatable({}, {__newindex = function (t, k, v) n = n + 1; t.p = v + 1 end})
  local ok, e = pcall(function () rec.p = 1 end)
  print(ok, n, (tostring(e):gsub("^.-:%d+: ", "")))
end

-- hooks see all of it
do
  local mt = {__newindex = function (t, k, v)
    t._v = v
  end, __index = function (t, k) return t._v end}
  local function run (n)
    local o, s = setmetatable({_v = 0}, mt), 0
    for i = 1, n do
      o.p = i
      s = s + o.p
    end
    return s
  end
  run(100); run(100)
  local ev = {}
  debug.sethook(function (e, l) ev[#ev + 1] = e:sub(1, 1) .. (l or "") end, "crl")
  run(3)
  debug.sethook()
  print(#ev, table.concat(ev, " "))
end

-- other stores: SETTABLE, SETI, SETTABUP, with the frame of tier 1
do
  local t = {}
  local mt = {__newindex = function (o, k, v) t[k] = (t[k] or 0) + v end}
  local o = setmetatable({}, mt)
  local E = setmetatable({}, mt)
  local function run (n) for i = 1, n do o[i % 3 + 0.5] = i; o[1] = i; o[i] = 1; o["a" .. i % 2] = i end end
  run(100); run(100)
  load("for i = 1, 100 do g = i; h = 2 end", "=g", "t", E)()
  print(t[0.5], t[1.5], t[1], t[50], t.a0, t.a1, t.g, t.h, next(o), next(E))
end
