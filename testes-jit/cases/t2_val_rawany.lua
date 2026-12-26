-- rawget of tables of several layouts, by a constant (t2.val.getraw) or another key
-- (t2.val.getraws), and math.type of values of any type (t2.val.mathtype)
local A, B = {x = "class", name = "a"}, {x = "class", y = 1}
A.__index = A; B.__index = B
local objs = {setmetatable({x = 1}, A), setmetatable({y = 2, x = 2.5}, B), {w = 1, x = A},
              setmetatable({z = 1}, A), setmetatable({z = 1, y = 3}, B)}
local function const (t) return rawget(t, "x") end
local function any (t, k) return (rawget(t, k)) end
local function named (v) return v == A and "A" or tostring(v) end
local function count (f, n, k)  -- the first 'n' objects
  local r, keys = {}, {}
  for i = 1, 400 do
    local v = named(f(objs[i % n + 1], k))
    if not r[v] then r[v] = 0; keys[#keys + 1] = v end
    r[v] = r[v] + 1
  end
  for i = 1, #keys do keys[i] = keys[i] .. "=" .. r[keys[i]] end
  table.sort(keys)
  return table.concat(keys, " ")
end
for n = 1, 5 do print(count(const, n), count(any, n, "x"), count(any, n, "name")) end
local long = ("long"):rep(20)
objs[2][long] = "found"
print(count(any, 5, "x"), count(any, 5, long), count(any, 2, long))
print(pcall(const, 1), pcall(any, objs[1]))

local vals = {1, 2.5, "s", A, true, print, 3, false}
local function types (l, n)
  local int, flt, no = 0, 0, 0
  for i = 1, n do
    local t = math.type(l[i % 8 + 1])
    if t == "integer" then int = int + 1 elseif t == "float" then flt = flt + 1
    elseif t == nil then no = no + 1 end
  end
  return int, flt, no
end
print(types(vals, 400)); print(types({1, 2.5, 3, 4.5, 5, 6, 7, 8}, 400))
print(types({"a", "b", "1", "2", "c", "d", "e", "f"}, 400), pcall(math.type))
