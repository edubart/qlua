-- The value compiler: float variables without a register that change places at the
-- end of a turn, while all integer registers are in use (this wrote to wild
-- addresses with LUA_JIT_FORCE=1)
local function mk(n) local t = {} for i = 1, n do t[i] = i * 0.5 end return t end
local function sel(p, q, i) if i % 2 == 0 then return p end return q end
local function put(t, k, v) t[k] = v end
local at = 0
local function f2(a, b, n)
  local s, x, y = 0.5, 1.5, 2.5
  local p1, p2, p3, p4, p5 = 0.5, 0.25, 1.5, 2.5, 3.5
  for i = 2, n - 1, 1 do p1 = p1 + x p2 = p2 * 0.5 + p1 p3 = p3 - p2 p4 = p4 * 0.25 + p3 p5 = p5 + p4 * 0.125
    put(b, i, s)
    if i == at then b = sel(b, b, i) end
    a[i] = x * 0.5 + s
  end
  return p1, p2, p3, p4, p5, b[3]
end
for i = 1, 200 do at = i % 9 == 0 and 5 or 0 local r = {f2(mk(16), mk(16), 14)} if i % 50 == 0 then print(table.unpack(r)) end end
