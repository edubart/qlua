-- tier 2: values that found no register of their own borrow one that is free
-- for a while ('lend'), and the result of an instruction may get the register
-- of an operand that is read there for the last time ('reuse').  Loops with
-- more values than registers, printed value by value; run by run.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

-- a - b, a // b, a % b, a << b with the register of b for the result, which
-- must not be written before b is read
case("operands", function ()
  local function f (n, a)
    local s, t, u, v = 0, 0, 0, 0
    for i = 1, n do
      local b = i * 3; local c = a - b
      local d = i + 7; local e = a // d
      local g = i | 1; local h = a % g
      local k = i & 15; local l = a << k
      s = s + c; t = t ~ e; u = u + h; v = v ~ l
    end
    return s, t, u, v
  end
  return f(300, 123456789)
end)

-- a value that a call or an exit reads from its slot, after its register went
-- to the result
case("stored", function ()
  local log = {}
  local function f (n, t)
    local s = 0
    for i = 1, n do
      local x = i * 5
      local y = x + s % 1000
      s = y - i
      if i % 50 == 0 then log[#log + 1] = tostring(x) .. ":" .. tostring(y) end
      t[i & 7] = x
    end
    return s
  end
  local t = {}
  local r = f(400, t)
  return r, table.concat(log, " "), t[0], t[1], t[7]
end)

-- copies that wait for their value while its register is taken again
case("copies", function ()
  local function f (n)
    local a, b, c, d = 1, 2, 3, 4
    for i = 1, n do
      local x = a + i
      a, b, c, d = b, c, d, x
      local y = a - x
      b, a = y, b
      if y % 7 == 0 then c = c ~ x end
    end
    return a, b, c, d
  end
  return f(333)
end)

-- more integers and floats alive than there are registers
case("many", function ()
  local function f (n, p)
    local a, b, c, d, e, g, h, k, l, m = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
    for i = 1, n do
      local x = p[i & 3] + a; local y = x ~ b; local z = y + c
      local w = z - x; local q = w * 3 + y
      a = b + w; b = c ~ q; c = d + 1; d = e - z; e = g + x; g = h ~ y
      h = k + q; k = l - w; l = m + z; m = a ~ i
    end
    return a, b, c, d, e, g, h, k, l, m
  end
  local function fl (n, p)
    local a, b, c, d, e, g, h, k, l, m = .1, .2, .3, .4, .5, .6, .7, .8, .9, 1.
    for i = 1, n do
      local x = p[i & 3] * a; local y = x - b; local z = y * .5 + c
      local w = z - x; local q = w * .25 + y
      a = b * .5 + w; b = c - q; c = d * .75; d = e - z; e = g * .5 + x
      g = h - y; h = k * .5 + q; k = l - w; l = m * .5 + z; m = a - w
    end
    return ("%.14g"):rep(10, " "):format(a, b, c, d, e, g, h, k, l, m)
  end
  local r = {f(500, {[0] = 3, 1, 4, 1})}
  return table.concat(r, " "), fl(500, {[0] = 1.5, .5, .25, 1.})
end)

-- tables from other tables, in more registers than there are: a copy of one
-- whose register was only borrowed has to be made before that is over
case("tables", function ()
  local n = 24
  local d, h = {}, {}
  for i = 1, n do
    d[i], h[i] = {}, {}
    for j = 1, n do
      d[i][j] = i == j and 0 or math.huge
      h[i][j] = 0
    end
  end
  for i = 1, n do
    for k = 1, 3 do
      local j = (i * 7 + k * 5) % n + 1
      if j ~= i then d[i][j] = i + k; h[i][j] = j end
    end
  end
  for k = 1, n do for i = 1, n do for j = 1, n do
    if d[i][k] + d[k][j] < d[i][j] then
      d[i][j] = d[i][k] + d[k][j]
      h[i][j] = h[i][k]
    end
  end end end
  local s, t = 0, 0
  for i = 1, n do for j = 1, n do
    s = s + d[i][j]; t = (t * 3 + h[i][j]) % 1000003
  end end
  return s, t
end)
