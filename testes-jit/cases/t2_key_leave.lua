-- tier 2: a float key without an integer value, again and again: a version of
-- the region gives this access to the code of tier 1 (point t2.key.leave: the
-- region would be left each time).  Numbers from LUA_JIT_THRESHOLD=0.
-- decide: entries 792; deopts 754;
local function f (t, u, n)
  local s = 0.0
  for i = 1, n do
    s = s + t[i / 2] * 0.5
    u[i / 4] = s
    s = s * 0.5 + i
  end
  return s
end
local t, u = {}, {}
for i = 1, 60 do t[i / 2] = i * 0.25; u[i / 4] = 0 end
for r = 1, 24 do
  local s = f(t, u, 60)
  if r > 20 then print(s, u[0.25], u[1], u[15]) end
end
