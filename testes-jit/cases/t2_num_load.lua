-- Loads of a number that is an integer or a float in no order, to which a float
-- is added at once: converted as they are loaded ('numload').
collectgarbage("stop")  -- (the same tables at the same places)

local N = 40
local function edges (n, seed)
  local t, x = {}, seed
  for i = 1, n do x = (x * 1103515245 + 12345) & 0x7fffffff; t[i] = (x >> 8) % N + 1 end
  return t
end

-- a field, an item, an item of a constant index; sums, differences and products
local function field (ps, es, w)
  for i = 1, #es do
    local p = ps[es[i]]
    p.sum = p.sum + w
    p.back = w + p.back
    p.prod = p.prod * w
  end
end
local function item (a, es, w)
  for i = 1, #es do
    local k = es[i]
    a[k] = a[k] + w
  end
end
local function const (rows, es, w)
  for i = 1, #es do
    local r = rows[es[i]]
    r[2] = r[2] + w
    r[3] = r[3] * 0.75
  end
end

local function pages (big)
  local ps = {}
  for i = 1, N do ps[i] = {sum = 0, back = big or i, prod = 1, name = "p" .. i} end
  return ps
end
local function rows ()
  local rs = {}
  for i = 1, N do rs[i] = {0, i, 1 << 60 | i} end
  return rs
end

local function show (name, ...) print(name, ...) end
local function hex (x) return math.type(x) .. string.format(" %a", x) end

for round = 1, 30 do
  local es = edges(60, round)
  local ps, a, rs = pages(), {}, rows()
  for i = 1, N do a[i] = (i % 3 == 0) and 0 or i // 1 end
  local w = 0.1 * round
  field(ps, es, w); item(a, es, w); const(rs, es, w)
  if round % 10 == 0 then
    local s, b, p, q, r, t = 0, 0, 0, 0, 0, 0
    for i = 1, N do
      s = s + ps[i].sum; b = b + ps[i].back; p = p + ps[i].prod
      q = q + a[i]; r = r + rs[i][2]; t = t + rs[i][3]
    end
    show(round, hex(s), hex(b), hex(p), hex(q), hex(r), hex(t))
  end
end

-- items that are not in the array: a row that has none at all
do
  local es, rs = edges(60, 31), rows()
  rs[es[60]] = {[2] = 7, [3] = 2.5}
  const(rs, es, 0.5)
  show(rs[es[60]][2], hex(rs[es[60]][3]), rs[es[1]][2])
end

-- integers that no float has, minus zero, infinity, nan
local es = edges(80, 7)
for _, v in ipairs{math.maxinteger, math.mininteger, (1 << 53) + 1, -0.0, 0, 1/0} do
  local ps = pages(v)
  for i = 1, N do ps[i].sum, ps[i].prod = v, v end
  field(ps, es, -0.0)
  local p = ps[es[1]]
  show(hex(p.sum), hex(p.back), p.prod ~= p.prod or hex(p.prod))
end

-- no number: a string that is one, a table with a metamethod, nil
local V = setmetatable({}, {__add = function (x, y) return 1000 end,
                            __mul = function (x, y) return 2000 end})
for _, v in ipairs{"10", "0x10", V, false} do
  local ps, a, rs = pages(), {}, rows()
  for i = 1, N do a[i] = i end
  local e = es[70]
  if v == false then v = nil end
  ps[e].sum, a[e], rs[e][2] = v, v, v
  show(pcall(field, ps, es, 0.5)); show(ps[e].sum, ps[es[1]].sum, ps[es[80]].back)
  show(pcall(item, a, es, 0.5)); show(a[e], a[es[1]], a[es[80]])
  show(pcall(const, rs, es, 0.5)); show(rs[e][2], rs[es[1]][2], rs[es[80]][3])
end
