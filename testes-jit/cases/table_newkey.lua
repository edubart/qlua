-- New short-string keys stored by SETFIELD/SETTABUP (ljit_s_table.c
-- T_NEWKEY: the first case of ltable.c 'insertkey' done inline).  The
-- tables must have what those have that the interpreter builds in this
-- process (under a hook, which keeps compiled code out, I6); every iteration
-- prints that verdict, the sorted contents, '#' and the values.  (The order is
-- not the same: templates have keys that most tables get later.)
-- Mutants: t1.newkey.mpfree (main position taken: another key would be
-- overwritten), t1.newkey.dummy (empty table: the shared dummy node),
-- t1.newkey.black (old table: barrier), t1.newkey.nilval (storing nil
-- creates no key), t1.newkey.newindex (__newindex must run); the last three
-- only on some hash seeds here, on every one in table_newkey_free.lua.
local function dump(t)
  local r = {}
  for k, v in pairs(t) do
    r[#r + 1] = tostring(k) .. "=" .. (type(v) == "table" and
      ("{" .. tostring(v[1]) .. "}") or tostring(v))
  end
  table.sort(r)
  return table.concat(r, " ") .. " #" .. #t
end

local function sorted(f, ...)  -- sorted dumps of f(...)
  local t = table.pack(f(...))
  for k = 1, t.n do t[k] = dump(t[k]) end
  return table.concat(t, " | ")
end

local function interp(f, ...)  -- f(...) in the interpreter
  debug.sethook(function () end, "", 1 << 30)
  local s = sorted(f, ...)
  debug.sethook()
  return s
end

local log = {}
local mtni = {__newindex = function (t, k, v)
  log[#log + 1] = k; rawset(t, k, v) end}
local mtidx = {__index = function (_, k) return "idx" .. k end}

local function ctor(i)
  local a = {x = i, y = i + 1, z = i + 2}        -- presized: 4 nodes
  local b = {}                                   -- dummy node
  b.p = i; b.q = i * 2; b.r = i * 3; b.s = nil; b.t = i * 4
  local c = {i, i + 1, k = i}                    -- array + one node
  c.m = i; c.n = i; c[3] = i
  local d = {u = 1, v = 2, w = 3, x = 4, y = 5}  -- 8 nodes, 3 free
  d.a = nil; d.b = i; d.c = nil; d.d = i; d.e = i; d.f = i
  local e = setmetatable({g = 1, h = 2}, (i % 2 == 0) and mtni or mtidx)
  e.i = i; e.j = i
  local f = {one = 1}                            -- 1 node, taken
  f.two = 2; f.three = 3
  return a, b, c, d, e, f, {}, {zz = e.zz, p = ({}).p}
end

for i = 1, 80 do
  local s = sorted(ctor, i)
  local si = interp(ctor, i)
  print(i, s, s == si, table.concat(log, ","))
end

-- new keys in old (black) tables: generational mode makes survivors of a
-- full collection old and black; the stored young values must survive
-- the following minor collections
collectgarbage("generational")
for i = 1, 70 do
  local old = {a = 1, b = 2, c = 3, d = 4, e = 5}  -- 8 nodes, 3 free
  collectgarbage()
  old.f = {i}; old.g = {i + 1}; old.h = {i + 2}
  for _ = 1, 3 do
    local junk = {}
    for j = 1, 200 do junk[j] = {j} end
    collectgarbage("step")
  end
  print("old", i, (dump(old)), old.f and old.f[1], old.g and old.g[1],
        old.h and old.h[1])
end
collectgarbage("incremental")

-- new globals (SETTABUP)
for i = 1, 70 do
  _ENV["nk_g" .. i % 5] = nil
  nk_a = i; nk_b = nil; nk_c = {i}
  print("glob", i, nk_a, nk_b, nk_c[1], rawget(_ENV, "nk_b"))
  nk_a = nil; nk_c = nil
end
