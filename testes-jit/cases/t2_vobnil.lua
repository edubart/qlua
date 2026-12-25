-- nils in new tables, as the new compiler sees them

-- the length of a constructor with a nil in the middle
local function len (n)
  local r = {}
  for i = 1, n do
    local a, b = {1, 2, 3, nil, 5}, {i, i, nil}
    r[#r + 1] = #a * 10 + #b
  end
  return r[1], r[n]
end
for i = 1, 5 do print("len", len(60)) end

-- a local that was nil when the region was compiled goes into a table that a C function
-- gets
for i = 1, 3 do
  for _, name in ipairs {"a", "b", "c", "d"} do
    local on = 0
    local function event () on = on + 1; return on end
    local o = setmetatable({}, {__index = event, __add = event})
    local m = getmetatable(o)
    print(name, rawget(m, "__add") == event, rawget(m, "__index") == event)
  end
end

-- a key without a value, which the collector takes away: its table still has the layout
-- of those where it has one
local function make (n, p, k)
  return {type = "t", name = n, prefix = p, value = k, parent = nil}
end
local list = {}
for i = 1, 60 do list[i] = make("n", i % 2 == 0 and "p" or nil, i) end
collectgarbage(); collectgarbage()
local function join (l)
  local s = ""
  for i = 1, #l do
    local a = l[i]
    s = s .. (a.prefix and a.prefix .. ":" or "") .. a.name
  end
  return s
end
local odd, even = {}, {}
for k = 20, 60 do local t = k % 2 == 1 and odd or even; t[#t + 1] = list[k] end
for i = 1, 30 do join(odd) end
print("dead", #join(even), #join(list))

-- the end of a loop where a number stops to fit into a float again and again
local function grows (n)
  local s = 1
  for i = 1, 70 do s = s * 2; if i == 65 then s = s + 0.5 end end
  return s
end
local function all (n)
  for i = 1, n do local ok, r = pcall(grows, i); if r ~= 16 then print(i, r) end end
end
all(30); all(30)
-- the array that a loop over it with 'ipairs' makes longer, and an exit after that loop
local function longer (a, n, t)
  local s, x, j = 0.0, -2, 1
  for i = n, 1, -1 do
    s = s * x
    t[#t] = x
    for j = n, 0, -1 do
      t[j] = 0
      s = s + a[j] * 1 / 4
      t[1] = a[i]
      for i, v in ipairs(t) do
        if i < 9 then t[#t + 1] = i end
        if i > 6 then break end
      end
    end
    j = i
  end
  return s, #t
end
do
  local a, G = {}, {}
  for i = 0, 18 do a[i] = i % 3 == 0 and i or i * 0.25 end
  for turn = 1, 16 do
    if turn == 6 then a[2] = "z" end
    if turn == 3 then for i = 1, 18 do a[i] = i end end
    print("longer", pcall(longer, a, 16, G))
    G = {}
  end
end

-- an object with an item 0 that is made after all, at an exit
local function item0 (a, b, n, k)
  local t = {[0] = 0}
  for i = k, n do
    local x = b[i] * 0.5
    a[n - i + 1] = x * i
  end
  return t
end
do
  local a, b = {}, {}
  for i = 0, 18 do a[i] = i; b[i] = 0.75 * i end
  for turn = 1, 16 do
    if turn == 7 then setmetatable(a, {__newindex = function (t, k, v) rawset(t, k, 9) end}) end
    local t = item0(a, b, 12, 4); print("item0", t[0], t[1], #t, a[9])
  end
end

-- the end of a loop over an iterator whose value is hardly ever read
do
  local function count3 (t, i) i = i + 1; if i <= 3 then return i, t[i] end end
  local iter
  local function turns (A, B, at, late, other)
    local i, n = 0, 0
    while i < 30 do i = i + 1
      for i1 in ipairs(A) do
        if i == 20 and i1 == at then iter = other end
      end
      for i1 in iter(B) do
        if late and i % 7 == 3 and i1 == at then setmetatable(B, {}) end
        n = n + 1
      end
    end
    return n
  end
  local kinds = {
    function (t) return ipairs(t) end, function (t) return count3, t, 0 end,
    function (t) return ipairs(t) end, function (t) return next, t, nil end,
    function (t) return ipairs(t) end, ipairs}
  for turn = 1, 40 do
    local A, B = {}, {}
    for i = 1, ({5, 0, 1, 9, 17})[turn % 5 + 1] do A[i] = i end
    for i = 1, ({3, 8, 0})[turn % 3 + 1] do B[i] = i end
    iter = ipairs
    print("turns", turn, pcall(turns, A, B, turn % 4 + 1, turn % 3 == 0, kinds[turn % 6 + 1]))
  end
end
