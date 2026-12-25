-- one place that makes records first and lists later: the later ones have no room
-- for the names of the records ('unlate', ljit_r_table.c; point t1.unlate)
local function new () return {} end
local records, lists = {}, {}
for i = 1, 100 do
  local o = new()
  o.head = i; o.tail = i; o.n = 2; records[i] = o
end
local function fill (from, to)
  for i = from, to do
    local o = new()
    o[1] = i; o[2] = i; lists[i] = o
  end
end
fill(1, 1000)
lists[3000] = false
collectgarbage()
local before = collectgarbage("count")
fill(1001, 2000)
collectgarbage()
print(os.getenv("LUA_JIT_FORCE") ~= nil or  -- (more regions take memory, too)
      (collectgarbage("count") - before) * 1024 / 1000 < 120)
local s = 0
for i = 1, 2000 do s = s + #lists[i] + lists[i][2] end
for i = 1, 100 do s = s + records[i].head + records[i].n + #records[i] end
print(s, next(new()))
