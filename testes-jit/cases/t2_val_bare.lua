-- t2.val.bare: numbers that a loop keeps in memory are stored without a tag: what an
-- earlier call left there must not be taken for an object at such an address
local function leave (n)  -- fills the stack above with tables
  local a, b, c, d, e, f, g, h = {}, {}, {}, {}, {}, {}, {}, {}
  if n > 0 then leave(n - 1) end
  return a, b, c, d, e, f, g, h
end
local function many (n, p)
  local a, b, c, d, e, f, g, h, i, j, k = p, p + 1, p + 2, p + 3, p + 4, p + 5, p + 6, p + 7, p + 8, p + 9, p + 10
  local s, t, u, v, w, x, y, z, q, r = p + .5, p + 1.5, p + 2.5, p + 3.5, p + 4.5, p + 5.5, p + 6.5, p + 7.5, p + 8.5, p + 9.5
  for m = 1, n do
    a, b, c, d, e, f = b + m, c ~ a, d + b, e ~ c, f + d, g ~ e
    g, h, i, j, k = h + f, i ~ g, j + h, k ~ i, a + j
    s, t, u, v, w = t + s, u - s, v + t, w - u, x + v
    x, y, z, q, r = y - w, z + x, q - y, r + z, s - q
  end
  return a ~ b ~ c ~ d ~ e ~ f ~ g ~ h ~ i ~ j ~ k, s + t + u + v + w + x + y + z + q + r
end
local function over (n)  -- has the same slots, and does not store what it does not need
  local s = 0
  for m = 1, n do
    local a, b, c, d, e, f, g, h, i, j = m, m + 1, m + 2, m + 3, m + 4, m + 5, m + 6, m + 7, m + 8, m + 9
    local k, l, o, p, q, r, t, u, v, w = a + b, b + c, c + d, d + e, e + f, f + g, g + h, h + i, i + j, j + a
    s = s + (k ~ l ~ o ~ p ~ q ~ r ~ t ~ u ~ v ~ w)
    collectgarbage(m % 2 == 0 and "collect" or "step")
  end
  return s
end
local function under (n)  -- (its slots are where those of 'many' end)
  local a, b, c, d, e, f, g, h, i, j, k, l = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
  local r = over(n)
  return r + a + b + c + d + e + f + g + h + i + j + k + l
end
local x, y, z
for turn = 1, 12 do
  leave(6)
  x, y = many(9, turn)
  z = under(3)
end
print(x, y, z)

-- a string that stays in memory is cut there
local function cut (str, n)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local t = {}
  for i = 1, n do
    t[i] = string.sub(str, i, i + 2)
    a, b, c, d, e, f, g, h = b + i, c ~ a, d + b, e ~ c, f + d, g ~ e, h + f, a ~ g
  end
  return table.concat(t, " "), a ~ b ~ c ~ d ~ e ~ f ~ g ~ h
end
for turn = 1, 5 do x, y = cut("the quick brown fox", 15 + turn) end
print(x, y)
