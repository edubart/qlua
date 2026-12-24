-- functions of many sizes, compiled and dropped: the room of their code is
-- used again for others of any size (all of it is 24 MB; these need over 40)
-- decide: rejected 615;
local s = 0
for i = 1, 800 do
  local t = {}
  for k = 1, 50 + i * 37 % 650 do t[k] = "s = s + (t.x" .. k .. " or n)" end
  local f = assert(load("local n, t = ...; local s = 0; for i = 1, 2 do " ..
                        table.concat(t, " ") .. " end return s"))
  s = s + f(i % 5, {x3 = i})
  f = nil
  if i % 20 == 0 then collectgarbage(); collectgarbage() end
end
print(s)
