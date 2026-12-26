-- Variables of a loop that have other types at the end of a turn than at its start:
-- what each has to hold is found step by step ('vwiden')

local function run (f, ...)
  local r
  for _ = 1, 4 do r = table.pack(f(...)) end
  for i = 1, r.n do r[i] = math.type(r[i]) or type(r[i]) == "table" and "table" or r[i] end
  print(table.unpack(r, 1, r.n))
end

-- a string or a table by turns
run(function (n)
  local x, c = "s", 0
  for i = 1, n do
    if type(x) == "string" then x = {i} else c = c + x[1]; x = "t" .. i end
  end
  return x, c
end, 41)

-- nil, a number, a string
run(function (n)
  local x, s
  for i = 1, n do
    if x == nil then x = i elseif x == i - 1 then x = "a" else x = nil end
    s = x or s
  end
  return x, s
end, 40)

-- an integer or a float, then nil
run(function (n)
  local x, k = 0, 0
  for i = 1, n do
    if i % 3 == 0 then x = i + .5 elseif i % 3 == 1 then x = i else x = nil end
    if x then k = k + x end
  end
  return x, k
end, 41)

-- values of any type change places at the end of each turn
run(function (t, n)
  local a, b, c = t[1], t[2], t[3]
  local r = {}
  for i = 1, n do
    r[#r + 1] = tostring(a)
    a, b, c = b, c, a
  end
  print(table.concat(r, " "))
  return a, b, c
end, {"x", 2, true}, 11)
run(function (t, n)
  local a, b = t[1], t[2]
  local i = 0
  while i < n do a, b = b, a; i = i + 1 end
  return a, b
end, {"x", 2.5}, 21)

-- a variable of the function around an inlined one
do
  local function outer (n)
    local v = 1
    local function set (i)
      for j = 1, 2 do v = (i + j) % 3 == 0 and "s" or i + .5 end
    end
    for i = 1, n do set(i) end
    return v
  end
  run(outer, 30); run(outer, 31)
end

-- a field of an object that is not made
run(function (n)
  local o = {v = 0, w = false}
  for i = 1, n do
    if i % 4 == 0 then o.v = "q" elseif i % 4 == 1 then o.v = i else o.v = i + .25 end
    o.w = o.v
  end
  return o.v, o.w
end, 43)
run(function (n)
  local p = {q = {v = 1}}
  for i = 1, n do p.q.v = i % 2 == 0 and i or i / 2 end
  return p.q.v
end, 42)

-- the first turn differs, in a loop around another
run(function (n)
  local s = 0
  for i = 1, n do
    local last
    for j = 1, 5 do last = {last and last[1] or i}; s = s + last[1] * .5 end
  end
  return s
end, 20)

-- over 'ipairs', 'pairs' and in a 'while'
run(function (t)
  local x, k = nil, 0
  for i, v in ipairs(t) do x = x == nil and v or type(x) == "table" and "u" or {x}; k = k + i end
  local y = 0
  for key, v in pairs(t) do y = key % 2 == 0 and v or tostring(y) end
  return x, y, k
end, {1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5})
