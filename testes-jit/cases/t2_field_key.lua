-- tier 2: fields of any value.  Once a node was found it is known to have its
-- key (LY_KEY) until some table gets a new key; stores of constants keep that
-- (tm_?setk), and fields that are nil at times are read by tm_ogetm.
local C = {}; C.__index = C
C.inherited = "from the class"

local function flags (o, n)              -- the same fields again and again
  local s = 0
  for i = 1, n do
    if o.held or (o.waiting and not o.pending) then s = s + 1 else s = s + 100 end
    o.held = false; o.waiting = true; o.name = "constant"; o.count = 7
    if o.held then s = s + 1000 end
    o.pending = i % 3 == 0; o.count = o.count + 1
    if o.pending then o.held = true; o.name = nil end
    if o.name == nil then s = s + 5; o.name = i end
    if o.held then s = s + 10000 end
    s = s + o.count
  end
  return s, o.held, o.waiting, o.pending, o.name, o.count
end
for r = 1, 4 do
  print(flags(setmetatable({held = r == 1, waiting = true, pending = false,
                            name = "x", count = 0}, C), 500))
end

-- a key without a value loses its node to a new key, of the same table or not
local function lose (o, k, n)
  local r = {}
  for i = 1, n do
    local t = {a = 1, b = 2, c = 3, d = 4}
    local x = t.a; t.a = true
    if t.a then t.a = nil end
    t[k] = i; t.e = i                    -- (they take free nodes)
    r[#r % 7 + 1] = tostring(t.a) .. t[k] .. t.e .. t.b
    local v = o.gone; o.gone = 1; o.gone = nil; o[k .. i % 5] = i; o.late = i
    r[#r % 7 + 1] = tostring(o.gone) .. tostring(o.late)
    o.gone = v; o.late = nil
  end
  return table.concat(r, " ")
end
for _, k in ipairs{"e", "f", "g", "hh", "iii", "jjjj", "zz", "w1"} do
  print(lose({gone = "g", x = 1, y = 2}, k, 300))
end

-- the same where the field had a value each time until now: a store of nil, and
-- the one node of the table goes to the other name (point t2.fact.new)
local function one () local t = {z = 1}; t.z = nil; return t end
local function evict (o, vals, ps, n)
  local r, x = 0, nil
  for i = 1, n do
    local p = ps[i]
    o.a = "first"; o.a = vals[i]
    p.b = i
    x = o.a
    if x then r = r + 1 end
  end
  return r, x, o.b
end
for r = 1, 3 do
  local o, vals, ps = {a = 1}, {}, {}
  for i = 1, 300 do vals[i] = i % 2 == 0 and "v" or i; ps[i] = one() end
  print(evict(o, vals, ps, 300))
  vals[1] = nil; ps[1] = o; o.a = 1
  print(evict(o, vals, ps, 1))
  o = {a = 1}; vals[1] = 1; ps[1] = one(); vals[300] = nil; ps[300] = o
  print(evict(o, vals, ps, 300))
end

-- nil at times: no metatable, one without '__index', a class, a function
local function opt (list, n)
  local a, b, c = 0, 0, 0
  for i = 1, n do
    local o = list[i % #list + 1]
    local v = o.spare
    if v == nil then a = a + 1; o.spare = i elseif v then b = b + 1; o.spare = nil
    else c = c + 1 end
    if o.inherited then c = c + 1 end
  end
  return a, b, c
end
local calls = 0
local lists = {
  {{x = 1}, {x = 1, y = 2, z = 3}, {spare = false, x = 1}},
  {setmetatable({}, {}), setmetatable({x = 1}, C), {inherited = 1}},
  {setmetatable({}, {__index = function (t, k) calls = calls + 1; return calls % 2 == 0 end}),
   setmetatable({x = 1}, setmetatable({__index = C}, C))},
}
for r = 1, 3 do
  for _, l in ipairs(lists) do print(opt(l, 700)); print(calls) end
end
C.spare = false                          -- the class has it now
for _, l in ipairs(lists) do print(opt(l, 100)) end
C.spare = nil
print(pcall(opt, {{x = 1}, 5}, 50))
print(pcall(opt, {{x = 1}, "str"}, 50))

-- linked nodes whose ends are nil
local function tree (d) if d > 0 then return {l = tree(d - 1), r = tree(d - 2), v = d} end end
local function sum (t)
  local s, st, top = 0, {t}, 1
  while top > 0 do
    local n = st[top]; top = top - 1
    s = s + n.v
    local l, r = n.l, n.r
    if l then top = top + 1; st[top] = l end
    if r ~= nil then top = top + 1; st[top] = r end
  end
  return s
end
for d = 1, 12 do io.write(sum(tree(d)), " ") end
print()

-- a constant object in an old table, with a collection after each store
collectgarbage("incremental")
local function gc (o, n)
  for i = 1, n do
    o.s = "a string constant"; o.t = o.s; o.s = nil
    if i % 50 == 0 then collectgarbage("step", 1) end
    o.s = o.t
  end
  collectgarbage()
  return o.s, o.t
end
print(gc({s = 1, t = 2}, 1000))
