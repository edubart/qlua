-- items of a new table whose contents the compiler does not know: read by what tier 1 saw
-- there, stored as what the read before it found
local unpack = table.unpack
local function sum (x, y, zero)      -- z[i] is read, then stored
  local z, c = setmetatable({unpack(zero)}, nil), 0
  for i = 1, #x do
    c = c + x[i] * y[i] + (z[i] or 0)
    z[i] = c & 0xff
    c = c >> 8
  end
  return z, c
end
local function fsum (x, zero)        -- the same with floats
  local z = setmetatable({unpack(zero)}, nil)
  for i = 1, #x do z[i] = z[i] + x[i] end
  return z
end
local function run (n, x, y, zero)
  local h = 0
  for _ = 1, n do
    local z, c = sum(x, y, zero)
    h = (h * 31 + c) % 1000003
    for i = 1, #z do h = (h * 31 + z[i]) % 1000003 end
  end
  return h
end
local a, b, zi, zf = {}, {}, {}, {}
for i = 1, 20 do a[i] = i * 7; b[i] = 200 - i; zi[i] = i % 3; zf[i] = i / 2 end
print(run(400, a, b, zi))
print(run(100, a, b, {}))            -- (items that are not there yet)
print(run(100, a, b, {1, 2, 3}))
local s = 0
for k = 1, 400 do s = s + fsum(b, zf)[k % 20 + 1] end
print(s)
for k = 1, 100 do s = s + fsum(b, zi)[k % 20 + 1] end
print(s, math.type(fsum(b, zi)[1]), math.type(fsum(b, zf)[1]))
print(pcall(sum, a, b, {{}}))
-- items that are objects or strings
local function names (list)
  local z, h = setmetatable({unpack(list)}, nil), 0
  for i = 1, #list do h = h + #z[i].name + z[i].n end
  return h
end
local function lens (list)
  local z, h = setmetatable({unpack(list)}, nil), 0
  for i = 1, #list do h = h + #z[i] end
  return h
end
local objs, strs = {}, {}
for i = 1, 20 do objs[i] = {name = ("x"):rep(i % 5), n = i}; strs[i] = ("y"):rep(i) end
s = 0
for _ = 1, 400 do s = s + names(objs) + lens(strs) end
strs[7] = {1, 2, 3}; objs[9] = setmetatable({}, {__index = {name = "abc", n = 1000}})
for _ = 1, 100 do s = s + names(objs) + lens(strs) end
print(s)
objs[3] = 5
print(pcall(names, objs))
