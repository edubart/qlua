-- tier 2: 't[k]' with a string in k, 'x == "name"' for one value after the other
collectgarbage("stop")
local N = 1200
local names = {"ab", "cd", "ef", "gh"}
local function stale () local v = "add"; v = false; return v end
local function look (t, ks, n)  -- numbers, tables, any value, only tested
  local a, b, c, d, last = 0, 0.5, 0, 0
  for i = 1, N do
    local k = ks[i % n + 1]
    a = a + t.int[k]; b = b + t.flt[k]
    c = c + t.tab[k].x
    local v = t.any[k]
    if v then last = v end
    if t.any[k] then d = d + 1 end
    if t.any[k] == nil then d = d + 10 end
  end
  return a, b, c, d, last
end
local function maps ()
  local t = {int = {}, flt = {}, tab = {}, any = {}}
  for i, k in ipairs(names) do
    t.int[k] = i; t.flt[k] = i / 4; t.tab[k] = {x = i}
    t.any[k] = ({true, false, "s", nil})[i]
  end
  return t
end
local t = maps()
print(look(t, names, 4)); print(look(t, names, 4))
t.int.ab = 2.5; t.flt.cd = 7  -- other types
print(look(t, names, 4)); print(look(t, names, 2))
t = maps(); t.any = setmetatable({}, {__index = {ab = 1, gh = false}})
print(look(t, names, 4))
t = maps()
for _, u in pairs(t) do u[1] = u.ab; u[2.5] = u.cd; u[true] = u.ef end
for _ = 1, 3 do print(look(t, {"ab", 1, 2.5, true}, 4)) end  -- other keys
t.int.cd = nil
print(pcall(look, t, names, 4))

local function absent (t, ks)  -- found by '__index' later on
  local a, b = 0, 0
  for i = 1, N do
    local v = t[ks[i % 4 + 1]]
    if v ~= nil then a = a + (v and 1 or 2) end
    if t[ks[i % 4 + 1]] then b = b + 1 end
  end
  return a, b
end
local t = {ab = true, cd = false}
for _ = 1, 3 do print(absent(t, names)) end
print(absent(setmetatable(t, {__index = {ef = 1, gh = false}}), names))

local function op (vs, n)
  local s = 0
  for i = 1, N do
    local o = vs[i % n + 1]
    if o == "add" then s = s + 1 elseif o == "sub" then s = s + 20
    elseif o ~= "mul" then s = s + 300 else s = s + 4000 end
  end
  return s
end
local ops = {"add", "sub", "mul", "div"}
print(op(ops, 4)); print(op(ops, 3))
local long = string.rep("add", 30)
for _, v in ipairs {stale(), 7, 0.5, long, {}} do
  ops[5] = v; print(op(ops, 5), op(ops, 5))
end
ops[2] = nil
print(op(ops, 5), op(ops, 5))
