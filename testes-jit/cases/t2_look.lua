-- tier 2: a field or an item that is only tested: loaded and tested in one step
collectgarbage("stop")
local N = 1500
local function fields (es)  -- true?  nil?  this string?  and read again later
  local a, b, c, d, last = 0, 0, 0, 0
  for i = 1, N do
    local e = es[i % #es + 1]
    if e.on then a = a + 1 end
    if not e.off then a = a + 3 end
    if e.link ~= nil then b = b + 1 end
    if e.link == nil then b = b + 3 end
    if e.op == "add" then c = c + 1 elseif e.op ~= "sub" then c = c + 5 end
    local v = e.val
    if v then d = d + v end
    v = e.off
    if v then last = v; d = d + (v == true and 1 or 2) end
  end
  return a, b, c, d, last
end
local function stale ()  -- false, with the bits of "add"
  local v = "add"; v = false
  return v
end
local function new (i)
  return {on = i % 3 == 0, off = i % 4 ~= 1, link = i % 5 ~= 0 or nil,
          op = i % 3 == 0 and "add" or i % 3 == 1 and "sub" or stale(), val = i}
end
local es = {}
for i = 1, 60 do es[i] = new(i) end
for i = 1, 60, 7 do es[i].on = nil; es[i].off = nil; es[i].op = nil end
for i = 2, 60, 7 do es[i].on = 0; es[i].off = i; es[i].link = false; es[i].op = "mul" end
print(fields(es)); print(fields(es))

local function items (t, u, n)  -- items: the array, then the hash part, absent
  local a, b = 0, 0
  for i = 1, N do
    local k = i % n + 1
    if t[k] then a = a + 1 end
    if not u[k] then a = a + 3 end
    if u[k] ~= nil then b = b + 1 end
    if t[3] then b = b + 5 end
    if t[4] == nil then b = b + 7 end
  end
  return a, b
end
local t, u = {}, {}
for i = 1, 16 do t[i] = i % 3 ~= 0; u[i] = i % 5 == 0 end
for i = 17, 40 do t[i * 2 - 17] = i; u[i * 2 - 17] = i % 2 == 0 end
print(items(t, u, 16)); print(items(t, u, 80)); print(items(t, u, 16))
t[4] = nil; u[2] = nil
print(items(t, u, 16))

-- an integer with the bits of the string "add", its address, is not the string
do
  local at = tonumber(string.format("%p", "add"))
  local function count (es)
    local n = 0
    for i = 1, 300 do
      local e = es[i % #es + 1]
      if e.op == "add" then n = n + 1 elseif e.op ~= "sub" then n = n + 1000 end
    end
    return n
  end
  local es = {{op = "add"}, {op = "sub"}, {op = "add"}}
  print(count(es), count(es))
  es[2].op = at
  print(count(es), count(es))
end
