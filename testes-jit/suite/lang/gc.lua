-- The collector as programs see it: weak tables, finalizers, modes and
-- parameters.  Prints only what does not depend on when it runs.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local cg = collectgarbage
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
p(cg "isrunning", cg "stop", cg "isrunning", cg "restart", cg "isrunning", type(cg "count"), cg(), cg "collect")
p(cg "incremental", cg "generational", cg "incremental"); try(cg, "nope"); try(cg, {}); try(cg, "param", "nope"); try(cg, "param")
for _, k in ipairs{"minormul", "majorminor", "minormajor", "pause", "stepmul", "stepsize"} do local old = cg("param", k); cg("param", k, 150); local new = cg("param", k); cg("param", k, old); print(k, old, new, cg("param", k)) end
for _, mode in ipairs{"incremental", "generational"} do
  cg(mode); print(mode)
  case("weak", function(i)
    if i % 10 ~= 1 then return end
    local wk, wv, wkv = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "v"}), setmetatable({}, {__mode = "kv"})
    local keep = {}
    for k = 1, 40 do
      local a, b = {}, {}
      if k % 4 == 0 then keep[#keep + 1] = a end
      wk[a] = b; wv[k] = a; wkv[a] = b; wk[k] = k; wv["s" .. k] = "str" .. k; wkv[k] = function() return a end
    end
    cg(); cg()
    return count(wk), count(wv), count(wkv), #keep
  end)
  case("ephemeron", function(i)
    if i % 10 ~= 1 then return end
    local e, last = setmetatable({}, {__mode = "k"}), {}
    local first = last
    for k = 1, 100 do local n = {}; e[last] = n; last = n end   -- a chain
    local loop = {}; e[loop] = {loop}; loop = nil
    last = nil; cg()
    local c = count(e); first = nil; cg(); cg()
    return c, count(e)
  end)
  case("finalizers", function(i)
    if i % 10 ~= 1 then return end
    local log = {}
    for k = 1, 5 do setmetatable({}, {__gc = function() log[#log + 1] = k end}) end
    cg(); local s = table.concat(log, " ")
    local back; do local o = setmetatable({v = 1}, {__gc = function(o) back = o end}) end   -- back to life, once
    cg(); local v = back.v; back = nil; cg()
    local late = setmetatable({}, {}); getmetatable(late).__gc = function() log[#log + 1] = "never" end; late = nil; cg()   -- not marked for it
    setmetatable({}, {__gc = 5}); setmetatable({}, {__gc = true}); cg()
    local n = 0; local function chain(k) if k > 0 then setmetatable({}, {__gc = function() n = n + 1; chain(k - 1) end}) end end chain(3); for _ = 1, 4 do cg() end
    return s, v, back, #log, n
  end)
  case("cycles", function(i) local w = setmetatable({}, {__mode = "v"}); for k = 1, 30 do local a, b = {}, {}; a.b = b; b.a = a; a.f = function() return b, w end; setmetatable(a, a); w[k] = a end cg(); return count(w) end)
  -- much garbage with live data in between
  case("work", function(i)
    local live, h = {}, 0
    for k = 1, 400 do
      local o = {id = k, s = "v" .. k % 50, f = function() return k end, t = {k, k + 0.5}}
      live[k % 37 + 1] = o
      if k % 5 == 0 then local x = live[(k * 7) % 37 + 1]; if x then h = (h * 31 + x.id + #x.s + x.f() + x.t[1]) % 1000003 end end
      if k % 150 == 0 then cg("step", 100) end
    end
    return h
  end)
  case("strings", function(i) local t = {} for k = 1, 300 do t[k % 20 + 1] = ("x"):rep(k % 60) .. k end return table.concat(t, ","):len() end)
end
cg "incremental"
-- old objects that point to new ones, closed upvalues, threads, metatables set later (barriers)
cg "generational"
case("barriers", function(i)
  local old = {t = {}, mt = {}}; local up; local function set(v) up = v end; local co = coroutine.wrap(function(v) while true do v = coroutine.yield(v) end end); co({0})
  cg(); cg()
  for k = 1, 30 do old.t[k] = {k}; set({k}); old[k] = setmetatable({}, {__index = {v = k}}); if k % 10 == 0 then cg("step") end end
  cg("step"); local s = 0
  for k = 1, 30 do s = s + old.t[k][1] + old[k].v end
  return s + up[1], co({5})[1]
end)
cg "incremental"
-- an error in a finalizer is a warning; closing the state runs the rest in order
if not T then   -- (the test library stops at a warning)
warn "@on"; setmetatable({}, {__gc = function() error "in gc" end}); cg(); setmetatable({}, {__gc = function() error({}) end}); cg(); warn("one ", "two"); warn "@off"; warn "no" end
for k = 1, 3 do _G["last" .. k] = setmetatable({}, {__gc = function() print("closing", k, _G["last" .. k] ~= nil) end}) end
setmetatable({}, {__gc = function(o) print "first"; setmetatable(o, getmetatable(o)) end})
