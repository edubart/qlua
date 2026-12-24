-- tier 2: items of arrays that are nil, false or true: stores write only the
-- tag, and a load before a test reads only the tag of a boolean (points t2.getb.*).  The
-- values left there are old ones: nothing may see them
local function mark (t, a, b)
  for i = a, b do t[i] = true end
  for i = a, b, 2 do t[i] = false end
  for i = a, b, 3 do t[i] = nil end
end
local function count (t, a, b)
  local yes, no = 0, 0
  for i = a, b do
    if t[i] then yes = yes + 1 end
    if not t[i] then no = no + i end
  end
  return yes, no
end
-- the value stays in its slot after the test
local function last (t, a, b)
  local v
  for i = a, b do
    v = t[i]
    if v then v = {v} else v = tostring(v) end
  end
  return type(v) == "table" and v[1] or v
end
local function andor (t, a, b)
  local s = 0
  for i = a, b do
    local v = t[i] and i or -i
    local w = t[i] or 0
    s = s + v + #type(w)
  end
  return s
end

-- objects, floats and integers, then the same places without values
for r = 1, 6 do
  local t = {}
  for i = 1, 60 do t[i] = (i % 4 == 0) and {i} or (i % 4 == 1) and i or
                          (i % 4 == 2) and i + 0.5 or "s" .. i end
  print(count(t, 1, 60)); print(andor(t, 1, 13), last(t, 1, 7))
  mark(t, 1, 60)
  collectgarbage()  -- the objects are gone
  print(count(t, 1, 60)); print(andor(t, 1, 60), last(t, 1, 60), last(t, 1, 59))
  local s = {}
  for i = 1, 60 do s[i] = tostring(t[i]) end
  print(table.concat(s, " "))
  local n, e = 0, 0
  for k, v in pairs(t) do n = n + k; assert(type(v) == "boolean") end
  for i = 1, 60 do
    if t[i] == true then e = e + 1 elseif t[i] == false then e = e + 100 end
    assert(t[i] == t[i] and rawequal(t[i], t[i]))
  end
  print(n, e, t[2] == t[3], t[2] == t[5], t[1] == t[4])
  local names = {[true] = "T", [false] = "F"}  -- as keys
  print(names[t[2]], names[t[3]], names[t[5]])
end

-- outside the array part: past its end, 0, negative, a hash part, huge
local h = {true, false, true, nil, [0] = true, [-3] = false, [1000] = true, x = 1}
for r = 1, 5 do
  print(count(h, -5, 8)); print(count(h, 990, 1003)); print(andor(h, -4, 4))
end
local function at (t, k, n)
  local c = 0
  for i = 1, n do if t[k] then c = c + 1 end end
  return c
end
for _, k in ipairs{0, 1, 2, 4, 5, -1, math.mininteger, math.maxinteger, 1 << 32, (1 << 32) + 1} do
  print(k, at(h, k, 40), at({true, true}, k, 40), at({}, k, 40))
end

-- '__index' for what is nil, '__newindex' for a store into it
local log = 0
local m = setmetatable({true, nil, false, nil, true, false},
  {__index = function (t, k) return k % 2 == 0 end,
   __newindex = function (t, k, v) log = log + k; if v ~= nil then rawset(t, k, v) end end})
for r = 1, 4 do
  print(count(m, 1, 12)); mark(m, 1, 6); print(log)
  for i = 1, 6 do io.write(tostring(rawget(m, i)), " ") end
  print()
end
-- a table that stops being one
print(pcall(count, nil, 1, 3))
print(select(2, pcall(count, 12, 1, 3)))
-- an array full of true, in the old generation, with new objects after it
local old = {}
for i = 1, 300 do old[i] = {i} end
collectgarbage()
mark(old, 1, 300)
for r = 1, 3 do
  for i = 1, 300, 3 do old[i] = {r} end
  collectgarbage("step")
  local s = 0
  for i = 1, 300 do local v = old[i]; if v and v ~= true then s = s + v[1] end end
  print(s, count(old, 1, 300)); mark(old, 1, 300)
end
