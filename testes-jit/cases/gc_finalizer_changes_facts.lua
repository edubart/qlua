-- A finalizer changes what a compiled loop knows (items, layouts, methods,
-- inlined functions, upvalues), at a GC point that is no call: a table, a
-- closure or a string made in the loop (test library, or a build with
-- HARDMEMTESTS).  Without the test library it runs inside a call.
-- no hooks
local T = rawget(_G, "T")
local function hot(name, body, setup)
  local src = "local fa, objs, cls, leaf, arm, R = ...; " .. (setup or "") .. " return function(n) local s = 0.0; for i = 1, n do " .. body .. " end return s end"
  return name, src
end
local progs = {
  {hot("items", "for j = 1, 12 do s = s + fa[j]; if j == 6 then arm(i) end; Q = {j}; s = s + fa[j] end")},
  {hot("field", "local o = objs[i % 4 + 1]; s = s + o.x; arm(i); Q = {i}; s = s + o.x; o.x = o.x + 1; local w = 'a' .. i; s = s + o.x")},
  {hot("meth", "local o = objs[i % 4 + 1]; s = s + o:m(i); arm(i); local f = function() return i end; s = s + o:m(i) + o.c")},
  {hot("inl", "s = s + leaf(i); arm(i); local q = {}; s = s + leaf(i); Q = {i, i}; s = s + leaf(i)")},
  {hot("up", "s = s + u; arm(i); local q = {}; s = s + u; u = u + 1; local q2 = {}; s = s + u", "local u = 1; R.set = function(v) u = v end;")},
  {hot("own", "local v = i; arm(i, function(x) v = x end); local q = {}; s = s + v; v = v + 1; local q2 = 'x' .. i; s = s + v")},
}
local muts = {
  function(E) E.fa[7] = 100 end, function(E) E.fa[7] = -1.5 end, function(E) for j = 13, 40 do E.fa[j] = j end end,
  function(E) for j = 1, 4 do E.objs[j].x = j end end, function(E) for j = 1, 4 do E.objs[j].x = j + 0.5 end end,
  function(E) for k = 1, 9 do for j = 1, 4 do E.objs[j]["z" .. k] = k end end end,
  function(E) E.cls.m = function(o, i) return i * 3 end end, function(E) E.cls.c = 9 end, function(E) E.cls.c = 0.5 end,
  function(E) for j = 1, 4 do setmetatable(E.objs[j], {__index = {m = function() return -1 end, c = 4}}) end end,
  function(E) for j = 1, 4 do E.objs[j].c = j end end,
  function(E) debug.upvaluejoin(E.leaf, 1, function() return E end and (function() local k = 7; return function() return k end end)(), 1) end,
  function(E) debug.setupvalue(E.leaf, 1, 2.5) end, function(E) debug.setupvalue(E.leaf, 1, 5) end,
  function(E) if E.R.set then E.R.set(3) end end, function(E) if E.R.set then E.R.set(0.25) end end,
  function(E) if E.last then E.last(11) end end, function(E) if E.last then E.last(1.75) end end,
}
collectgarbage("incremental")
if T then collectgarbage("param", "stepsize", 0)  -- (a step at every check)
else collectgarbage("stop") end
for _, p in ipairs(progs) do
  local name, src = p[1], p[2]
  for mi, m in ipairs(muts) do
    local E = {fa = {}, objs = {}, cls = {}, R = {}}
    for j = 1, 12 do E.fa[j] = j + 0.5 end
    E.cls.__index = E.cls; E.cls.m = function(o, i) return i + 1 end; E.cls.c = 2
    for j = 1, 4 do E.objs[j] = setmetatable({x = j, y = 1}, E.cls) end
    E.leaf = (function() local k = 3; return function(x) return x * k end end)()
    local on, pend = false, false
    local function arm(i, set)
      E.last = set
      if on and i % 5 == 0 and not pend then
        pend = true
        local z = setmetatable({}, {__gc = function() pend = false; m(E) end}); z = nil
        if T then T.gcstate("pause"); T.gcstate("sweepend"); T.gcstate("callfin")  -- the next check calls it
        else collectgarbage() end
      end
    end
    local f = load(src)(E.fa, E.objs, E.cls, E.leaf, arm, E.R)
    for r = 1, 20 do f(10) end
    on = true
    local r = {}
    for k = 1, 6 do local ok, v = pcall(f, 23); r[k] = tostring(v) end
    -- (with the test library the turn where the finalizer runs is not always the same: a
    --  table that a region need not make is counted at the end of the turn)
    if not T then print(name, mi, table.concat(r, " "))
    elseif name == "items" or name == "meth" or name == "inl" then print(name, mi, r[5], r[6])
    else print(name, mi, #r) end
  end
end
