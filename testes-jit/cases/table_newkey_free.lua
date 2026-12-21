-- The guards of T_NEWKEY (ljit_s_table.c) on every string-hash seed: the
-- first key put in a presized empty table has a free main position whatever
-- its hash, so the store reaches the guard under test (in table_newkey.lua
-- the key may collide and take the generic path instead).
-- Mutants: t1.newkey.newindex, t1.newkey.nilval, t1.newkey.black.
local create = table.create or function () return {} end

-- __newindex (a function, a table) must run, and the table stay empty
local log
local mtf = {__newindex = function (t, k, v) log = k .. "=" .. v end}
local other
local mtt = {__newindex = setmetatable({}, {__newindex = function (t, k, v)
  other = k .. "=" .. v end})}
for i = 1, 80 do
  local f = setmetatable(create(0, 8), mtf)
  local t = setmetatable(create(0, 8), mtt)
  log, other = nil, nil
  f.new = i; t.new = i
  print("newindex", i, log, other, next(f), next(t))
end

-- storing nil creates no key: 'next' does not know it
for i = 1, 80 do
  local t = create(0, 8)
  t.gone = nil
  print("nilval", i, pcall(next, t, "gone"))
end

-- a new value in an old (black) table survives a minor collection: only the
-- table refers to it ('put' has returned), so without the barrier the
-- collection frees it, which the weak table shows
local weak = setmetatable({}, {__mode = "v"})
local function put (t, i)
  local v = {i}
  weak[1] = v
  t.val = v
end
collectgarbage("generational")
for i = 1, 80 do
  local t = create(0, 8)
  collectgarbage()     -- 't' is old now
  put(t, i)
  collectgarbage("step")
  local alive = weak[1] ~= nil
  print("black", i, alive, alive and t.val[1])
  if not alive then os.exit(1) end   -- (t.val was freed)
end
collectgarbage("incremental")
