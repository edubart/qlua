-- Every way compiled code stores a reference, with the collector in each of
-- its states (T.gcstate) in incremental mode, and with containers and values
-- of each age in generational mode.  After each store the invariants are
-- checked (T.checkmemory); after more collections the stored object must be
-- whole.  Needs the test library (diff-ltests); without it plain steps are
-- used and only the results are compared.
local T = rawget(_G, "T")
local check = T and T.checkmemory or function() end
local states = {"propagate", "enteratomic", "sweepallgc",
  "sweepfinobj", "sweeptobefnz", "sweepend", "callfin", "pause"}
local cg = collectgarbage
local function tostate(s)
  if T then T.gcstate(s) else cg("step", 1) end
end

local function new(i) return {id = i, sub = {i}} end
local cls = {}; cls.__index = cls
local stores, fresh, getuc = (function()  -- (so that these upvalues are closed)
local uc, uo
local c, h = {}, {}         -- containers
local getuc = function() return uc end

-- each stores the new object 'o' (alive nowhere else afterwards) in a hot
-- loop: 'n' iterations, the last one stays
local stores = {
  field = function(n, st) for j = 1, n do st(j); c.f = new(j) end return c.f end,
  field2 = function(n, st) local t = c; for j = 1, n do local o = new(j); st(j); t.f = o; t.n = j; t.n = t.n + 1 end return c.f end,
  newfield = function(n, st) for j = 1, n do c.g = nil; local o = new(j); st(j); c.g = o end return c.g end,
  newfieldh = function(n, st) for j = 1, n do for k = 1, 9 do c["x" .. k] = nil end; local o = new(j); st(j); for k = 1, 9 do c["x" .. k] = o end end return c.x9 end,
  newfields = function(n, st)
    local q = c.q
    for j = 1, n do
      q.p1, q.p2, q.p3, q.p4, q.p5 = nil, nil, nil, nil, nil
      local o = new(j); st(j)
      q.p1 = o; q.p2 = o; q.p3 = new(j); q.p4 = o; q.p5 = new(j)
    end
    return q.p5
  end,
  newfield1 = function(n, st)  -- (one node: the key never collides)
    local q = c.q1
    for j = 1, n do q.p1 = nil; st(j); q.p1 = new(j) end
    return q.p1
  end,
  item = function(n, st) for j = 1, n do local o = new(j); st(j); c[3] = o end return c[3] end,
  itemv = function(n, st) local t = c; for j = 1, n do local o = new(j); st(j); for k = 1, 4 do t[k] = o; o = {id = o.id, sub = o.sub} end end return c[4] end,
  append = function(n, st) local o; for j = 1, n do c.a = {}; local t = c.a; st(j); for k = 1, 9 do t[k] = new(j) end end return c.a[9] end,
  appendold = function(n, st) local t = c.b; for j = 1, n do local o = new(j); st(j); t[#t + 1] = o; if #t > 40 then for k = #t, 1, -1 do t[k] = nil end; t[1] = o end end return t[#t] end,
  insert = function(n, st) local t = c.b; for j = 1, n do local o = new(j); st(j); table.insert(t, o) end return table.remove(t) end,
  insert1 = function(n, st) local t = c.b; for j = 1, n do local o = new(j); st(j); table.insert(t, 1, o) end return table.remove(t, 1) end,
  move = function(n, st) local t = c.b; for j = 1, n do t[#t + 1] = new(j); t[#t + 1] = j; st(j); table.remove(t, #t - 1); table.remove(t) end t[1] = new(n) return t[1] end,
  hashint = function(n, st) for j = 1, n do local o = new(j); st(j); c[1000] = o end return c[1000] end,
  strkey = function(n, st) local k = "f"; for j = 1, n do local o = new(j); st(j); c[k] = o end return c.f end,
  swap = function(n, st) c[1] = new(1); c[2] = new(2); for j = 1, n do c[1] = new(j); st(j); c[1], c[2] = c[2], c[1] end return c[2] end,
  mt = function(n, st) for j = 1, n do local o = new(j); o.__index = o; st(j); setmetatable(h, o) end return getmetatable(h) end,
  mt1 = function(n, st) for j = 1, n do setmetatable(h, nil); local o = new(j); o.__index = o; st(j); setmetatable(h, o) end return getmetatable(h) end,
  upclosed = function(n, st) for j = 1, n do local o = new(j); st(j); uc = o end return uc end,
  upclosed2 = (function() local v, k = 0, 0; return function(n, st) for j = 1, n do local o = new(j); st(j); k = k + 1; v = o; k = k + 1 end return v end end)(),
  upclosedl = (function() local v = 0; return function(n, st) for j = 1, n do st(j); for i = 1, 4 do v = new(j) end end return v end end)(),
  upopen = function(n, st)
    local v; local s = function(x) v = x end; local g = function() return v end
    for j = 1, n do local o = new(j); st(j); s(o) end; uo = g; return g() end,
  upown = function(n, st)
    local v; local g = function() return v end
    for j = 1, n do st(j); v = new(j) end; uo = g; return g() end,
  upfresh = function(n, st) for j = 1, n do local v = new(j); local g = function() return v end; st(j); v = new(j); uo = g end return uo() end,
  upclose = function(n, st) for j = 1, n do local v; uo = function() return v end; st(j); v = new(j) end st(n) return uo() end,
  closure = function(n, st) for j = 1, n do local v = new(j); st(j); c.fn = function() return v end end return c.fn() end,
  setup = function(n, st) for j = 1, n do local o = new(j); st(j); debug.setupvalue(getuc, 1, o) end return getuc() end,
  join = function(n, st) for j = 1, n do local v = new(j); local g = function() return v end; st(j); debug.upvaluejoin(getuc, 1, g, 1) end return getuc() end,
  setlist = function(n, st) for j = 1, n do c.l = {st(j), new(j), new(j), {new(j)}} end return c.l[4][1] end,
  ctor = function(n, st) for j = 1, n do c.l = {q = new(j), st(j), z = new(j)} end return c.l.q end,
  co = function(n, st)
    local co = coroutine.wrap(function(x) local v = x; uo = function() return v end; uc = function(y) v = y end; while true do coroutine.yield() end end)
    co(1); for j = 1, n do local o = new(j); st(j); uc(o) end co = nil; return uo() end,
  loaded = function(n, st) local f; for j = 1, n do local o = new(j); st(j); f = load("local a = ...; return function() return a end")(o) end st(1) c.lf = f return f() end,
  glob = function(n, st) for j = 1, n do local o = new(j); st(j); GX = o end return GX end,
}
local function fresh() c = {f = 0, n = 0, 0, 0, 0, 0, b = {}, [1000] = 0, a = {}, l = 0, fn = 0, q1 = {p1 = 1}, q = {p1 = 1, p2 = 1, p3 = 1, p4 = 1, p5 = 1}}; h = {}; uc = 0 end
return stores, fresh, getuc
end)()
local names = {}; for k in pairs(stores) do names[#names + 1] = k end; table.sort(names)

local function ok(o, n) return type(o) == "table" and o.id == n and o.sub[1] == n end

-- T.checkmemory wrongly rejects an open upvalue of age old1 with a new value
-- (testobjref1 in ltests.c, Lua 5.5.1): no check for these in generational mode
local open = {upopen = true, upown = true, upfresh = true, upclose = true, join = true, co = true}

local weak = setmetatable({}, {__mode = "k"})
for _, name in ipairs(arg[1] and {arg[1]} or names) do
  local f = stores[name]
  local good, n = 0, 0
  cg("incremental"); fresh()
  for r = 1, 4 do
    for si, s in ipairs(states) do
      local nst = 0
      local o = f(5, function() nst = nst + 1; if nst % 2 ~= r % 2 then check() else
        if r > 2 then tostate("pause") end  -- (what was stored into before is gray)
        tostate(s) end end)
      weak[o] = true
      check()
      for _, s2 in ipairs{"sweepallgc", "pause"} do tostate(s2); check() end
      n = n + 1; if ok(o, 5) then good = good + 1 end
      o = nil; cg("step", 0)
    end
    -- dropped values are found through the container only
    local o = f(5, function() tostate(states[r]) end); o = nil
    cg(); check()
  end
  cg("generational"); fresh()
  local check = open[name] and function() end or check
  for age = 0, 4 do
    for vage = 0, 3 do
      for _ = 1, age do cg("step") end
      local o = f(4, function(j) check(); if j <= vage then cg("step") end end)
      if name ~= "join" then weak[o] = true end  -- (a bug of Lua 5.5.1: 'o' is gray
          -- already, marked with the upvalue by the barrier of upvaluejoin,
          -- so that an old table gets no barrier for it)
      check()
      for _ = 1, 4 do cg("step"); check() end
      n = n + 1; if ok(o, 4) then good = good + 1 end
      o = nil
      if vage == 3 then fresh() end
    end
  end
  print(name, good, n)
end
