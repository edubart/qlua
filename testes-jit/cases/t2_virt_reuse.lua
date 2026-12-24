-- a table that is not created, in a slot that a later call of a library function
-- uses again: the table does not escape by that call
-- decide: entries 2; deopts 0;
local floor = math.floor
local s = 0
for i = 1, 5000 do
  do local l = {i, i + 2, 3} s = s + l[1] + l[2] * l[3] end
  s = (s + floor(i / 7) + math.max(i, 5)) % 1000003
end
print(s)
s = 0
for i = 1, 5000 do
  do local t = {x = i, y = 1} s = s + t.x - t.y end
  if ("hello"):sub(i % 5 + 1, i % 5 + 1) == "l" then s = s % 65521 end
end
print(s)
