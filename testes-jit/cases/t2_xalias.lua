-- tier 2, fixed-node field access under attack: every fact a straight-line
-- span relies on (slot holds a table, lsizenode, key at node, value tag)
-- is broken by something in the loop body: stores through an alias (two
-- locals, the table in its own field, the same table as an upvalue or a
-- global) of nil, strings, integers where floats were read; metamethod
-- call-outs (__len, __index, __newindex, __concat run Lua code inside the
-- region) that rehash the table, move keys, attach metatables, install
-- hooks or yield; the table slot reassigned on a rare iteration; inner
-- while/repeat loops; errors caught by handlers that read the locals.
-- (Loops have no plain calls: tier 2 rejects those regions.)
-- (every result of the 60 runs is printed, not only the first and last:
-- a wrong value on a rare (it, table layout) combination must show)
local HOT = tonumber(os.getenv("JITDIFF_HOT")) or 60
local function case (name, f)
  local all = {}
  for it = 1, HOT do
    local r = table.pack(pcall(f, it))
    for i = 1, r.n do r[i] = tostring(r[i]) end
    all[#all + 1] = table.concat(r, " ", 1, r.n)
  end
  print(name, table.concat(all, "; "))
end

local up = {}                    -- the loop's table, also as an upvalue
local function fill(t, n) for q = 1, n do t["z" .. q] = q end end
local function mkt(k)
  if k == 1 then return {x = 1.5, y = 2.5, z = 0.5} end
  if k == 2 then local t = {z = 0.5}; t.y = 2.5; t.x = 1.5; return t end
  if k == 3 then local t = {x = 1.5, y = 2.5, z = 0.5}; fill(t, 9); return t end
  return {x = 1, y = 2, z = 3}
end

-- __len on a proxy: a call-out running Lua code mid-span (it acts on its
-- own count, so no branch of the loop body splits the span around it)
local act, lcount, ltrig = 0, 0, -1
local victim
local P = setmetatable({}, {__len = function()
  lcount = lcount + 1
  if lcount ~= ltrig then return 1 end
  local t = victim
  if act == 1 then fill(t, 40)                         -- rehash
  elseif act == 2 then local v = t.x; t.x = nil; fill(t, 20); t.x = v  -- move key
  elseif act == 3 then t.x = "s"
  elseif act == 4 then t.x = 7
  elseif act == 5 then t.y = nil; setmetatable(t, {__index = function(_, k) return 0.125 end})
  elseif act == 6 then for q = 1, 40 do t["z" .. q] = nil end; collectgarbage()
  elseif act == 7 then t.x = nil
  elseif act == 8 then fill(t, 3); t.x = t.z; t.z = 0.25  -- same size, values swapped
  end
  return 1
end})

local function lenloop(t, n)
  victim = t
  local s = 0.0
  for i = 1, n do
    local a = t.x
    s = s + a + t.y + t.z
    local k = #P
    s = s + t.x * 2 + t.y + t.z    -- after the call-out: checked again
    t.y = t.x
  end
  return s
end
for what = 1, 8 do
  case("len" .. what, function(it)
    local t = mkt(it % 4 + 1)
    act, lcount, ltrig = what, 0, (it % 3 == 0) and 17 or (it % 3 == 1) and 2 or -1
    return lenloop(t, 30)
  end)
end

-- two locals on one table: in-span stores through the alias
local function alias2(t, u, n, v, when)
  local s = 0.0
  for i = 1, n do
    s = s + t.x + t.y
    if i == when then u.x = v else u.x = u.x + 1 end
    s = s + t.x + u.y + t.x       -- 'b' after the store through u
    u.y = t.y * 0.5
    s = s + u.y
  end
  return s
end
for vi, v in ipairs{0.25, 3, "4", false, nil} do
  case("alias2_" .. vi, function(it)
    local t = mkt(it % 4 + 1)
    local u = (it % 5 == 0) and mkt(1) or t
    return alias2(t, u, 25, v, (it % 2 == 0) and 11 or -1)
  end)
end

-- the table in its own field; the slot rewritten through it
local function selfref(t, alt, n, when)
  local s = 0
  for i = 1, n do
    s = s + t.x
    local w = t.self
    w.x = w.x + 1
    s = s + t.x + w.x
    if i == when then t.self = alt end
    t = t.self                    -- rewritten (same table, mostly)
    s = s + t.x
  end
  return s
end
case("selfref", function(it)
  local t = mkt(it % 4 + 1); t.self = t
  local alt = mkt(4); alt.self = alt
  return selfref(t, alt, 20, (it % 4 == 0) and 9 or -1)
end)

-- the loop's table is also an upvalue: SETTABUP of an absent key is a
-- call-out that inserts (rehash) between two accesses through the slot
local function upins(n, when)
  local t = up
  local s = 0.0
  for i = 1, n do
    s = s + t.x + t.y
    if i == when then up.q1 = i; up.q2 = i; up.q3 = i; up.q4 = i; up.q5 = i end
    s = s + t.x + t.y + t.z
    up.y = up.y + 0.5             -- native store through the upvalue
    s = s + t.y
  end
  return s
end
case("upins", function(it)
  up = mkt(it % 3 + 1)
  return upins(20, (it % 2 == 0) and 7 or -1), up.y
end)

-- through a global: SETFIELD on _ENV
local function glob(t, n, when)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    if i == when then GT.x = "9"; GT.w1 = 1; GT.w2 = 2; GT.w3 = 3 end
    s = s + t.x + t.y
    GT.y = 1.25
  end
  return s
end
case("glob", function(it)
  local t = mkt(it % 4 + 1); GT = t
  return glob(t, 15, (it % 3 == 1) and 5 or -1)
end)

-- __newindex and __index function call-outs (absent keys) between accesses
local function newidx(t, m, n)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    m.absent = i                  -- __newindex rehashes t
    s = s + t.x + t.y + m.missing -- __index sets t.y to an integer
    t.x = t.x + 0.5
  end
  return s
end
case("newidx", function(it)
  local t = mkt(it % 4 + 1)
  local cnt = 0
  local m = setmetatable({}, {
    __newindex = function(_, k, v) cnt = cnt + 1; if cnt % 7 == 0 then fill(t, cnt % 30) end end,
    __index = function(_, k) if cnt % 11 == 0 then t.y = cnt end; return 0.5 end})
  return newidx(t, m, 30)
end)

-- the table slot reassigned on a rare iteration, then read again
local function reassign(t, o, n, when)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    if i == when then t = o end
    s = s + t.x + t.y
    t.z = t.x
  end
  return s
end
case("reassign", function(it)
  local o = (it % 2 == 0) and mkt(3) or {y = 1.0, x = 2.0}
  return reassign(mkt(it % 4 + 1), o, 20, (it % 3 == 0) and 13 or -1)
end)

-- fields and the array part of one table: append/shrink/replace mid-loop,
-- keys at the array border, the array migrating to the hash part
local function arrf(t, n, when)
  local s = 0.0
  for i = 1, n do
    s = s + t.x + t[1]
    t[2] = t.x
    s = s + t.x + t[2]
    if i == when then t[1] = nil; t[2] = nil end
    local k = #P                  -- (call-out: __len)
    t[1] = s
    s = s + t.y
  end
  return s
end
case("arrf", function(it)
  local t = mkt(it % 4 + 1)
  t[1] = 1.0; t[2] = 2.0
  if it % 3 == 0 then for q = 3, 40 do t[q] = q end end
  act = (it % 5 == 0) and 1 or 0
  victim = t
  return arrf(t, 20, (it % 2 == 0) and 8 or -1)
end)

-- inner while and repeat loops reading and writing fields
local function inner(t, u, alt, n)
  local s = 0.0
  for i = 1, n do
    local w = 0
    while w < 3 do
      s = s + t.x
      u.x = u.x * 0.5
      s = s + t.x
      w = w + 1
    end
    repeat
      s = s + t.y
      t.y = t.y + 1
      w = w - 1
    until w <= 0
    if i % 7 == 0 then u = alt end
  end
  return s
end
case("inner", function(it)
  local t = mkt(it % 4 + 1)
  return inner(t, (it % 2 == 0) and t or mkt(1), (it % 3 == 0) and t or mkt(2), 20)
end)

-- a hook installed by a call-out (count hook reads locals) and removed
local hk = setmetatable({}, {__len = function()
  debug.sethook(function() local n, v = debug.getlocal(2, 2) end, "", 3)
  return 0
end})
local unhk = setmetatable({}, {__len = function() debug.sethook(); return 0 end})
local function hooked(t, n)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    if i == 5 then s = s + #hk end
    s = s + t.x + t.y
    if i == 15 then s = s + #unhk end
    t.x = t.x + 1
  end
  return s
end
case("hooked", function(it) return hooked(mkt(it % 4 + 1), 20) end)

-- a coroutine yields inside a call-out (__len); while it is suspended its
-- table is rehashed and its fields change type
local yl = setmetatable({}, {__len = function() return coroutine.yield(1) end})
local function ylo(t, n)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    s = s + #yl + t.x + t.y
    t.y = t.y + 1
  end
  return s
end
case("yield", function(it)
  local t = mkt(it % 4 + 1)
  local co = coroutine.wrap(ylo)
  local r = co(t, 12)
  local k = 0
  while r == 1 do
    k = k + 1
    if k == 4 then fill(t, 30) elseif k == 6 then t.x = 2 elseif k == 8 then t.y = "1" end
    r = co(0)
  end
  return r
end)

-- errors (field turned into a string/nil through the alias) caught by a
-- handler that reads the loop's locals
local function errl(t, u, n, when, v)
  local s = 0.0
  for i = 1, n do
    s = s + t.x
    if i == when then u.x = v end
    s = s * 0.5 + t.x
  end
  return s
end
case("err", function(it)
  local t = mkt(it % 4 + 1)
  local v = ({{}, "abc", nil, true})[it % 4 + 1]
  return xpcall(errl, function(m)
    local _, s = debug.getlocal(2, 6)
    return tostring(m) .. " s=" .. tostring(s)
  end, t, t, 20, (it % 2 == 0) and 6 or -1, v)
end)

-- __concat call-out rehashing the table between field reads
local cc = setmetatable({}, {__concat = function(a, b) fill(victim, 33); return "c" end})
local function conc(t, n)
  local s, str = 0.0, ""
  for i = 1, n do
    s = s + t.x
    str = cc .. "x"
    s = s + t.x + t.y
  end
  return s, str
end
case("concat", function(it) local t = mkt(it % 4 + 1); victim = t; return conc(t, 10) end)
