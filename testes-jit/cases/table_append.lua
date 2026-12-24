-- t[n + 1] = v past a full array of n items ('luaJ_append', ljit_r_table.c;
-- also SETI and table.insert)
-- must leave the array and hash parts that 'rehash' (ltable.c) chooses.
-- Mutation points t1.append.*
local create, move, unpack = table.create, table.move, table.unpack
local insert = table.insert
local SRC = {}
for i = 1, 200 do SRC[i] = i end

local function seti (n)  -- function (t, v) t[n] = v end, with a constant n
  return load(("local t, v = ...; t[%d] = v"):format(n))
end
local function set (t, k, v) t[k] = v end
for i = 1, 80 do set({}, 1, i) end  -- compile at any threshold

-- the keys in 'next' order: array part, then hash part (integer keys only:
-- the order in the hash part does not depend on the hash seed)
local function order (t)
  local r = {}
  for k in next, t do r[#r + 1] = tostring(k) end
  return table.concat(r, " ")
end

-- size of the array part of the table that 'build' returns (a new one per
-- call; >= 4 items): emptied, then given items k and k - 1 in this order,
-- 'next' finds k - 1 first only if both are in the array part (else the
-- first assignment frees the array, and k has the first node)
local function asize (build)
  local size = 4
  for k = 5, 300 do
    local t = build()
    for i in next, t do t[i] = nil end
    t[k] = true; t[k - 1] = true
    if next(t) ~= k - 1 then break end
    size = k
  end
  return size
end

-- full arrays of every size, not only powers of 2
local mk = {
  ctor = function (n) return {unpack(SRC, 1, n)} end,
  create = function (n)
    local t = create(n)
    for i = 1, n do t[i] = i end
    return t
  end,
  move = function (n) return move(SRC, 1, n, 1, create(n)) end,
  loop = function (n)
    local t = {}
    for i = 1, n do t[#t + 1] = i end
    return t
  end,
  insert = function (n)
    local t = {}
    for i = 1, n do insert(t, i) end
    return t
  end,
}
for _, name in ipairs{"ctor", "create", "move", "loop", "insert"} do
  local new = mk[name]
  for _, n in ipairs{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 15, 16, 17, 31, 32,
                     33, 63, 64, 65, 100, 127, 128} do
    local t, f = new(n), seti(n + 1)
    set(t, n + 1, -1)
    local t2 = new(n)
    f(t2, -2)
    print(name, n, #t, t[n + 1], t[n + 2], #t2, t2[n + 1],
          asize(function () local t = new(n); set(t, n + 1, 1); return t end),
          asize(function () local t = new(n); f(t, 1); return t end))
    assert(order(t) == table.concat(SRC, " ", 1, n + 1))
  end
end

-- table.insert into a full array: at the end, and at a position (which
-- moves items: point t1.lib.insert.append); the same memory as by index
for _, n in ipairs{1, 2, 3, 4, 7, 8, 16, 31} do
  local t, u, w = mk.ctor(n), mk.ctor(n), mk.ctor(n)
  collectgarbage(); collectgarbage("stop")
  local m0 = collectgarbage("count")
  insert(t, "e")
  local m1 = collectgarbage("count")
  set(w, n + 1, "e")
  local m2 = collectgarbage("count")
  insert(u, 1, "f")
  collectgarbage("restart")
  print("insert", n, #t, t[n + 1], #u, u[1], u[n + 1], (m1 - m0) * 1024,
        (m2 - m1) * 1024)
end

-- every set of holes in arrays of 1 to 7 items: the key may go to the hash
-- part, and the array shrink (n + 1 is no power of 2 plus 1 for all of
-- them: '#' looks at the hash part, with the hash seed, only when t[n + 1]
-- is there and the array's last item is not nil)
for n = 1, 7 do
  local r = {}
  for mask = 0, (1 << n) - 1 do
    local function build ()
      local t = mk.create(n)
      for i = 1, n do if mask >> (i - 1) & 1 == 1 then t[i] = nil end end
      set(t, n + 1, true)
      return t
    end
    local t = build()
    local len = #t
    r[#r + 1] = order(t) .. ":" .. asize(build) ..
      ((len == 0 or t[len] ~= nil) and t[len + 1] == nil and "" or "!")
  end
  print("holes", n, table.concat(r, ","))
end
-- (one of 16 items with only the last)
do
  local function build ()
    local t = mk.create(16)
    for i = 1, 15 do t[i] = nil end
    set(t, 17, true)
    return t
  end
  print("holes", 16, order(build()), asize(build))
end

-- nil creates no key: the array does not grow
for _, n in ipairs{4, 6, 8, 64} do
  local function build () local t = mk.ctor(n); set(t, n + 1, nil); return t end
  print("nil", n, #build(), order(build()), asize(build))
end

-- not the next key
for _, k in ipairs{-1, 0, 6, 7, 9, 2^40 // 1 | 0, math.maxinteger, math.mininteger} do
  local t = {1, 2, 3, 4}
  set(t, k, "v")
  print("key", k, t[k], t[1], t[4], t[5], #t == 4 or #t)
end

-- a hash part keeps its keys (also when the new key is found there)
do
  local t = {1, 2, 3, 4, x = "x"}
  set(t, 5, 5)
  print("hash", t.x, t[5], #t)
  t = {1, 2, 3, 4, [5] = 5, [7] = 7}
  set(t, 5, "new")
  print("hash", t[5], t[7])
end

-- a small hash part without room stays as it is: the same keys, order and
-- memory as with 'rawset', which goes to 'rehash'
do
  local function put (t) t[#t + 1] = #t end
  local names = {}
  for i = 1, 40 do names[i] = "k" .. i; names[-i] = "l" .. i * i end
  local function ref (t) rawset(t, #t + 1, #t) end
  local mks = {
    function () return {[0] = 5} end,
    function () return {n = 1} end,
    function () return {[-1] = 1, [2.5] = 3} end,
    function () return {[3] = 1} end,  -- moves to the array
    function () return {[4] = 1, x = 1} end,
    function () return {a = 1, b = 2} end,
    function () return {a = 1, b = 2, c = 3} end,  -- room for one
    function () return {a = 1, b = 2, c = 3, d = 4} end,
    function () return {a = 1, b = 2, c = 3, d = 4, e = 5, f = 6} end,
    function () local t = {a = 1}; t.a = nil; return t end,
    function () local t = {a = 1, b = 2}; t.b = nil; return t end,
    -- the keys may change places when they are put in again ("place"): one
    -- pair in four, whatever the hash seed
    function (i) return {[names[i]] = 1, [names[-i]] = 2} end,
    function (i)
      return {[names[i]] = 1, [names[-i]] = 2, a = 3, i = 4}
    end,
    function () return setmetatable({n = 1}, {__index = {}}) end,
    function () return setmetatable({n = 1}, {__newindex = function () end}) end,
  }
  local function keys (t)
    local r = {}
    for k in next, t do r[#r + 1] = tostring(k) end
    return table.concat(r, " ")
  end
  for i, mk in ipairs(mks) do
    local ok = true
    for n = 1, 40 do
      collectgarbage(); collectgarbage("stop")
      local m0 = collectgarbage("count")
      local t = mk(n)
      for _ = 1, n do put(t) end
      local m1 = collectgarbage("count")
      local u = mk(n)
      for _ = 1, i == #mks and 0 or n do ref(u) end
      local m2 = collectgarbage("count")
      collectgarbage("restart")
      ok = ok and keys(t) == keys(u) and m1 - m0 == m2 - m1 and t[n] == u[n]
      t.new, u.new = 1, 1
      t[-7], u[-7] = 1, 1
      ok = ok and keys(t) == keys(u)
    end
    print("fullhash", i, ok)
  end
end

-- metatables: __newindex (a function, a table) runs and 't' stays; without
-- it the item is set
for i = 1, 3 do
  local log, other = nil, {}
  local t = setmetatable({1, 2}, {__newindex = function (t, k, v)
    log = k .. "=" .. v end})
  set(t, 3, i)
  local u = setmetatable({1, 2}, {__newindex = other})
  set(u, 3, i)
  local w = setmetatable({1, 2}, {__index = other})
  set(w, 3, i)
  print("mt", log, t[3], #t, rawget(u, 3), other[3], w[3], #w)
end

-- not a table
for _, x in ipairs{5, 1.5, "s", true, print} do
  print("notable", pcall(set, x, 1, 1))
end
print("notable", pcall(set, nil, 1, 1))

-- a new item in an old (black) table survives a minor collection
do
  local weak = setmetatable({}, {__mode = "v"})
  local function put (t, k)
    local v = {k}
    weak[1] = v
    t[k] = v
  end
  collectgarbage("generational")
  for i = 1, 40 do
    local t = {1, 2, 3, 4}
    collectgarbage()  -- 't' is old now
    put(t, 5)
    collectgarbage("step")
    local alive = weak[1] ~= nil
    print("black", i, alive, alive and t[5][1])
    if not alive then os.exit(1) end  -- (t[5] was freed)
  end
  collectgarbage("incremental")
end

-- the table stays in the dead slot where luaV_finishset anchors it (see
-- table_deadslot_anchor.lua), and nothing for nil
do
  local trig = setmetatable({}, {__index = function ()
    local r = {}
    for i = 1, 14 do
      local n, v = debug.getlocal(2, i)
      if not n then break end
      r[#r + 1] = (type(v) == "string" or type(v) == "number") and v or type(v)
    end
    return table.concat(r, " ")
  end})
  local function f (n, v)
    local t = {1, 2, 3, 4}
    do local a, b, c, d, e, f, g, h = "S1", "S2", "S3", "S4", "S5", "S6",
                                      "S7", "S8" end
    set(t, n, v)
    local s = trig.x
    return s
  end
  collectgarbage("stop")  -- (it clears dead slots)
  for i = 1, 3 do print("dead", f(5, 1), f(5, nil)) end
  collectgarbage("restart")
end

-- memory errors, and emergency collections, in the resize (test library)
if T then
  collectgarbage()
  for _, n in ipairs{0, 1, 4, 6, 8, 64} do
    for m = 0, 2 do
      local t = mk.ctor(n)
      T.alloccount(m)
      local ok, msg = pcall(set, t, n + 1, "v")
      T.alloccount()
      print("alloccount", n, m, ok, msg, #t, order(t), t[n + 1], T.querytab(t))
      set(t, n + 1, "w")  -- the table still works
      print("", #t, t[n + 1], T.querytab(t))
      t = mk.ctor(n)
      T.alloccount(m)
      ok, msg = pcall(insert, t, "v")
      T.alloccount()
      print("", ok, msg, #t, order(t), t[n + 1], T.querytab(t))
    end
    collectgarbage()
    local t, junk = mk.ctor(n), mk.ctor(200)
    local item = {n}
    junk = nil
    T.totalmem(T.totalmem() + 8)  -- the block fits only after a collection
    local ok, msg = pcall(set, t, n + 1, item)
    T.totalmem(0)
    item = nil
    collectgarbage()
    print("emergency", n, ok, ok and t[n + 1][1], #t)
  end
end
