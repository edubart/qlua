-- string.sub with two different positions is no reason to give the loop up:
-- only sub(s, i, i) has code of its own in regions
-- decide: compiled 1, rejected 0;
local sub = string.sub
local x, c, s = 0, 0, ("abcab"):rep(60)
for i = 1, 299 do
  x = x * 3 % 1021 + i
  x = x + (i & 7) * 2 - 1
  if sub(s, i, i + 1) == "ab" then c = c + 1 end
end
print(x, c)
