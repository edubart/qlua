-- A field that is nil on one way before new ones are added (t2.obj.latenil): a new key
-- may take its node, so 'next' lists the fields in another order.  Where they are depends
-- on the hash seed: several names.
local src = [[
local T = ...
return function (n)
  for i = 1, n do
    local o = {ff = i, a@ = i}
    if i % 3 == 1 then o.a@ = nil end
    o.hh = 1; o.c@ = i
    T[1] = o
  end
end]]
local function list (t)
  local s = {}
  for k in next, t do s[#s + 1] = k end
  return table.concat(s, " ")
end
local bad = 0
for m = 1, 16 do
  local T = {}
  local f = load((src:gsub("@", m)))(T)
  for k = 1, 4 do f(60) end
  for n = 30, 32 do
    f(n)
    local o = {ff = 1, ["a" .. m] = 1}  -- (one step after the other, not compiled)
    if n % 3 == 1 then o["a" .. m] = nil end
    rawset(o, "hh", 1); rawset(o, "c" .. m, 1)
    if list(o) ~= list(T[1]) then bad = bad + 1 end
  end
end
print(bad)
