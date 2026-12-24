-- '#t' where t[hint] is empty: emptied stacks and queues, tables with holes,
-- hints of 0 and at the end of the array, a hash part that goes on
local function len (t) return #t end
local out = {}
local function put (...) out[#out + 1] = table.concat({...}, " ") end

local function stack (n)
  local t, s = {}, 0
  for _ = 1, 4 do
    for i = 1, n do t[#t + 1] = i end
    while #t > 0 do s = s * 3 % 1000003 + #t; t[#t] = nil end
    s = s + #t + len(t)
  end
  return s
end
for n = 1, 20 do put("stack", n, stack(n)) end

local function queue (n)
  local q, s = {}, 0
  for i = 1, n do
    q[#q + 1] = i
    if i % 3 ~= 0 then s = s + table.remove(q, 1) + #q end
    while #q > 5 do s = s + table.remove(q) * #q end
  end
  while #q > 0 do s = s + table.remove(q, 1) end
  return s * 10 + #q
end
put("queue", queue(500))

-- every pattern of holes, read twice (the first answer moves the hint)
local function holes (size, first)
  local s = 0
  for m = 0, (1 << size) - 1 do
    local t = table.pack(table.unpack({1, 2, 3, 4, 5, 6, 7, 8}, 1, size))
    t.n = nil
    if first then s = s * 7 % 1000003 + #t end
    for i = size, 1, -1 do
      if m >> (i - 1) & 1 == 0 then t[i] = nil end
      if m & 3 == i & 3 then s = s * 7 % 1000003 + #t end
    end
    local a = len(t); local b = #t
    s = (s * 31 + a * 9 + b) % 1000003
    t[a + 1] = true; s = (s * 31 + #t) % 1000003
    t[1] = nil; s = (s * 31 + #t * 9 + len(t)) % 1000003
  end
  return s
end
for size = 1, 8 do put("holes", size, holes(size), holes(size, true)) end

-- the array is full and the hash part goes on
local function more (n)
  local s = 0
  for i = 1, n do
    local t = {1, 2, 3, x = i}
    t[4] = 4; s = s * 5 % 1000003 + #t
    t[5] = 5; s = s * 5 % 1000003 + #t
    t[3] = nil; s = s * 5 % 1000003 + #t
    t[2] = nil; t[1] = nil; s = s * 5 % 1000003 + #t
  end
  return s
end
put("more", more(300))
print(table.concat(out, "\n"))
