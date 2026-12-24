-- tier 2: table.insert and table.remove in a loop may change what is known of its items: all are floats
-- ('items'), one is in a register ('carry'), a row stays the same ('keeps') (t2.tab.items)
local remove, insert = table.remove, table.insert
local function flt(t, u, n, v)
  local s = 0.5
  for j = 1, 2 do
    for i = 1, n do
      s = s + t[i]
      remove(u)
      insert(u, v)
    end
  end
  return s
end
local function mk(n) local t = {} for i = 1, n do t[i] = i + 0.5 end return #t > 0 and t end
local A, B, V = {}, {}, {}
for k = 1, 200 do A[k] = mk(40); B[k] = k > 150 and A[k] or mk(40); V[k] = k > 150 and (k % 2 == 0 and 7 or "8") or 0.5 end
for k = 1, 200 do print(k, flt(A[k], B[k], 40, V[k])) end
-- the item of the turn before, in a register ('carry')
local function car(t, u, n, v)
  for j = 1, 2 do
    for i = 2, n do
      t[i] = t[i - 1] + 0.5
      remove(u) insert(u, v)
    end
  end
  return t[n]
end
-- a row kept in the loop ('keeps')
local function rows(o, m, n, v)
  local s = 0
  for j = 1, 2 do
    for i = 1, n do
      s = s + o.m[2][i]
      remove(m) insert(m, v)
    end
  end
  return s
end
local C, D = {}, {}
for k = 1, 200 do
  C[k] = {m = {mk(40), mk(40)}, r = mk(40)}; for i = 1, 40 do C[k].r[i] = i * 2.5 end
  local _ = #C[k].m
  D[k] = k > 150 and C[k].m or {mk(40), mk(40)}; _ = #D[k]
  A[k] = mk(20) B[k] = k > 150 and A[k] or mk(20)
end
for k = 1, 200 do print("carry", k, pcall(car, A[k], B[k], 20, V[k] == 0.5 and 0.5 or 7)) end
for k = 1, 200 do print("rows", k, rows(C[k], D[k], 40, C[k].r)) end
