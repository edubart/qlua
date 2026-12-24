-- tier 2: operands of which nothing is known are taken for integers; the
-- first that is a float makes the next version take them all for floats, and
-- one more that is an integer, for any number ('noidea' in ljit_r_tr.c),
-- instead of one version for each of them.
-- decide: compiled 9, rejected 0; entries 558; deopts 5;
local function get (o, i) return (select(i, table.unpack(o))) end
local function clear ()  -- nothing to learn from what lies in the stack
  local a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w
end
local function floats (o)
  local a = get(o, 1); local s = a + a
  local b = get(o, 2); s = s - b * b
  local c = get(o, 3); if c < c + 1 then s = s + 1 end
  local d = get(o, 4); s = s + -d
  local e = get(o, 5); if e <= e * 2 then s = s + 2 end
  local f = get(o, 6); return s * f
end
local function both (o)
  local a = get(o, 1); local s = a + a
  local b = get(o, 2); s = s - b * b
  local c = get(o, 3); if c < c + 1 then s = s + 1 end
  local d = get(o, 4); s = s + -d
  local e = get(o, 5); if e <= e * 2 then s = s + 2 end
  local f = get(o, 6); return s * f
end
for i = 1, 40 do
  local o = {i + 0.5, 1.5, i * 0.25, 3.5, i / 8, 0.5 * i}
  clear()
  print(floats(o))
  o = {i + 0.5, i, i * 0.25, 3, 4.5, i}
  clear()
  print(both(o))
end
