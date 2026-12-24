-- tier 2: a call where one of two functions is known by a fact when the edges
-- of the region are planned, but no more when it is emitted ('fixup' makes it
-- weaker): only the edge to that function is there (point t2.call.edge)
local K = 3
local function neg (x, y) return (K - x) + (- x) end
local function snd (v, x) return x end
local function last (...) local x, y, z = ...; return z end
local fs = {last, snd, neg, snd, neg, snd, math.abs, neg}
local g = last
local function run (b, t, n)
  local p, c, k = 1e308, nil, 0
  for i = -2, n do
    p = p ^ 2
    b = g(-3, i, b)
    c = g(i, i)
    p = t[1]
    G = p
    k = k + 1
  end
  return b, k, c
end
for it = 1, 120 do
  if it % 14 == 3 then g = fs[it // 14 % #fs + 1] end
  local r = table.pack(pcall(run, nil, it > 19 and {it % 3 == 0 and 1.5 or it} or nil, it % 9 + 1))
  print(it, r[1], r[1] and r[2], r[3], r[4], G)
end
