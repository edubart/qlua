-- a slot of a loop that holds a value or nil gets one of another type, or nil: the
-- loop's values are not those of the turn before
do
  local function count(n, t)
    local c = 0
    for i = 1, n do
      if t then c = c + 1 t = t.next end
    end
    return c
  end
  local L for i = 1, 4 do L = {next = L} end
  local X = {next = 0.5}
  for k = 1, 60 do
    print(k, count(30, L), count(30, nil), pcall(count, 30, X))
  end
end
do
  local function sum(n, m, w)
    local t, s = nil, 0
    for i = 1, n do
      if t then s = s + t end
      if t == nil then if i % m == 0 then t = i end
      elseif i % 5 == 0 then t = i % w == 0 and 0.5 or nil end
    end
    return s, t
  end
  for k = 1, 60 do print(k, sum(50, k % 7 + 1, k < 30 and 1000 or 3)) end
end
-- more results wanted than a library function gives: nil, not what an earlier call left
do
  local function num(n, s, u)
    local c = 0
    for i = 1, n do
      local a, b = u:find("ab")
      local r, q = tonumber(s)
      if q then c = c + 1 end
      c = c + (a - a) + (b - b)
    end
    return c
  end
  local function sub(n, u)
    local c = 0
    for i = 1, n do
      local x, y, z = u:gsub("a", "b")
      if z then c = c + 1 end
      c = c + y
    end
    return c
  end
  for i = 1, 5 do print(num(2000, "12", "xab"), num(200, "0x10", "xab"), sub(200, "xab")) end
end
