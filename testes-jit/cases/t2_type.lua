-- decide: compiled 67, rejected 0;
-- 'type(x) == "name"' in regions, called by its global name: tier 1 has one
-- stencil for 'type' and 'math.type', which must not hide what is called.
-- (All loops here are compiled; before, those with 'type' were not.)
local ud, th = io.stdout, coroutine.create(print)
local vals = {1, 2.5, "s", true, false, {}, print, ud, th, function () end, -0.0, "table"}
vals[14] = 3  -- (13 is nil)
local names = {"nil", "boolean", "number", "string", "table", "function",
               "thread", "userdata", "integer", "float", "no value", "light userdata"}

-- each name against each kind of value, both ways of the test
for _, name in ipairs(names) do
  local src = [[
    local vals, n = ...
    local a, b, c = 0, 0, 0
    for i = 1, n do
      local v = vals[i % 14 + 1]
      if type(v) == "NAME" then a = a + 1 end
      if type(v) ~= "NAME" then b = b + 1 end
      while type(v) == "NAME" do c = c + 1; v = c % 2 == 0 and v or nil; if c % 3 == 0 then break end end
    end
    return a, b, c]]
  src = src:gsub("NAME", name)
  local f = assert(load(src, "=t"))
  print(name, f(vals, 4200))
  print(name, load(string.dump(f, true))(vals, 4200))  -- (without names)
end

-- one kind of value first, another later
local function kind (v)
  if type(v) == "number" then return 1 end
  if type(v) == "table" then return 2 end
  if type(v) == "string" then return 3 end
  return 4
end
local function run (f, v, n) local s = 0 for i = 1, n do s = s + f(v) end return s end
for i = 1, 14 do print(i, run(kind, vals[i], 3000)) end

-- of what was just computed, and of a new table
local function made (x, n)
  local s = 0
  for i = 1, n do
    if type(x + i) == "number" then s = s + 1 end
    local t = {x = i, y = x}
    if type(t) == "table" and type(t.x) == "number" then s = s + t.x end
    if type(t.y) == "string" then s = s + 0.5 end
    if type(t.z) == "nil" then s = s + 1 end
  end
  return s
end
print(made(1, 3000), made(1.5, 3000), made("7", 3000))
print(pcall(made, {}, 3))

-- the result is used again
local function used (n)
  local s, last = 0, nil
  for i = 1, n do
    local t = type(vals[i % 14 + 1])
    if t == "number" then s = s + #t elseif t ~= "table" then s = s + 1 end
    last = t
  end
  return s, last
end
print(used(4200))

-- 'math.type' has the same name; other functions with it, also in between
local function mt (type, n)
  local a, b, c = 0, 0, 0
  for i = 1, n do
    local v = vals[i % 14 + 1]
    if v ~= nil then
      if type(v) == "integer" then a = a + 1 end
      if type(v) == "number" then b = b + 1 end
      if type(v) == nil then c = c + 1 end
    end
  end
  return a, b, c
end
for _ = 1, 3 do
  print(mt(math.type, 3000)); print(mt(type, 3000))
  print(mt(function (v) return v == 1 and "number" or "integer" end, 3000))
end
local function swapped (n)
  local s, old = 0, type
  for i = 1, n do
    if i == n // 2 then type = math.type elseif i == n - 9 then type = old end
    if type(i) == "number" then s = s + 1 elseif type(i) == "integer" then s = s + 1000 end
  end
  return s
end
for _ = 1, 3 do print(swapped(4000)) end

-- the usual tree walk, inlined at its leaves
local function count (t)
  if type(t) ~= "table" then return 1 end
  local n = 0
  for i = 1, #t do n = n + count(t[i]) end
  return n
end
local function build (d) if d == 0 then return d end return {build(d - 1), "x", build(d - 1), 2.5} end
print(count(build(8)), count(7))
