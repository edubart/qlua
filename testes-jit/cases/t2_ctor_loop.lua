-- a loop right after a constructor sets one of its table's fields: no part of
-- the constructor, although a jump forward gets to the loop's head first
-- ('from', ljit.c).  The field is taken out again, and a key with the same main
-- position takes its node: 't.d = i' must not write there.  Which key has that
-- position depends on the seed of the hashes, so there are many.
local src = [[
local x, n = ...
local s, bad = 0.5, 0
for j = 1, n do
  local v
  local i = 0
  local t = {a = 1, b = 2, c = 3}
  if x then v = 1 end
  repeat
    t.d = i
    s = s * 0.5 + i; s = s * 0.25 + j; s = s * 0.5 - i; s = s + j * 0.5
    s = s * 0.5 + 1.5; s = s - 0.25 * i; s = s * s * 0.001; s = s + 0.5 * j
    t.d = nil
    if i == 0 then t.KEY = 100 end
    i = i + 1
  until i > 7
  s = s * 0.5 + i; s = s * 0.25 + j; s = s * 0.5 - i; s = s + j * 0.5
  bad = bad + t.KEY
end
return bad]]
for k = 0, 24 do
  local f = load((src:gsub("KEY", "k" .. k)))
  local r = {}
  for i = 1, 6 do r[i] = f(true, 150) end
  print(k, table.concat(r, " "))
end
