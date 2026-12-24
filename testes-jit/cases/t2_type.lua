-- 'type(x) == "..."' in regions: one test of the tag; all types, inlined functions
-- and operators, both ways of the test, what it leaves, 'type' and x that change
-- decide: inlined: compiled 16,
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]):gsub("0x%x+", "PTR") end
  print(table.concat(t, " "))
end
local co = coroutine.create(function () end)
local all = {1, 1.5, "s", true, false, {}, print, function () end, co, io.stdout, ("x"):rep(50)}
all.n = #all + 1   -- (and a nil)

-- each name, against each value
for _, name in ipairs{"nil", "number", "string", "boolean", "table", "function",
                      "thread", "userdata", "light userdata", "no such"} do
  local f = load(([[
    local v, n = ...
    local eq, ne, un = 0, 0, 0
    for i = 1, n do
      local x = v[i %% v.n + 1]
      if type(x) == "%s" then eq = eq + i end
      if type(x) ~= "%s" then ne = ne + i end
      if not (type(x) == "%s") then un = un + 1 end
    end
    return eq, ne, un]]):format(name, name, name))
  show(name, f(all, 240))
end

-- what it knows must hold after the test, and the slot of the result is free
local function classify (x)
  if type(x) == "number" then return x + 1
  elseif type(x) == "table" then return x.v or -1
  elseif type(x) == "string" then return #x
  else return 0 end
end
do
  local s = 0
  for i = 1, 300 do s = s + classify(i) end
  show(s)
  for i = 1, 300 do s = s + classify(all[i % all.n + 1]) end
  show(s)
  for i = 1, 300 do s = s + classify(i > 200 and {v = i} or i) end
  show(s)
end

-- the result is used, too
do
  local s, last = 0, nil
  for i = 1, 200 do
    local t = type(all[i % 3 + 1])
    if t == "number" then s = s + 1 end
    last = t
  end
  show(s, last)
  for i = 1, 200 do last = type(i) == "number" and type(last) end
  show(last)
end

-- operators and methods that ask; tables that are not created
do
  local V = {}
  V.__index = V
  local function new (x, y) return setmetatable({x = x, y = y}, V) end
  V.__mul = function (a, b)
    if type(b) == "number" then return new(a.x * b, a.y * b)
    elseif type(a) == "number" then return new(a * b.x, a * b.y) end
    return a.x * b.x + a.y * b.y
  end
  V.__add = function (a, b) return new(a.x + b.x, a.y + b.y) end
  local v, w, s = new(1, 2), new(3, 0.5), 0
  for i = 1, 300 do
    local u = v * i + w * 0.5
    s = s + (u * w + (2 * u) * v) % 7
    if type(u) == "table" then s = s + 1 end
    if type(u) ~= "table" then s = s - 100 end
  end
  show(s)
end

-- 'type' is replaced for a while; math.type is another function
do
  local old = type
  local function run (n, at, ch)
    local s = 0
    for i = 1, n do
      if type(i) == "number" then s = s + 1 end
      if math.type(i) == "integer" then s = s + 1000 end
      if i == at then ch() end
    end
    return s
  end
  show(run(100, 0))
  show(run(100, 50, function () type = function () return "table" end end))
  type = old
  show(run(100, 50, function () type = math.type end))
  type = old
  show(pcall(run, 100, 50, function () type = nil end))
  type = old
  show(run(100, 50, function () math.type = old end))
  show(pcall(function () for i = 1, 100 do if type() == "nil" then error() end end end))
end

-- the loop ends in the test; a jump back
do
  local i, s = 0, 0
  repeat i = i + 1; s = s + i until type(all[i]) == "table"
  show(i, s)
  local list = {}
  for k = 1, 200 do list = {list} end
  local d = 0
  while type(list) == "table" do list = list[1]; d = d + 1 end
  show(d)
end
