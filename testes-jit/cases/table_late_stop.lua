-- objects of one place whose late ones have a field more, when loops know where
-- the fields of the first ones are: the place does not learn that field then
-- ('latekey'), which here shows in the size of objects without it
local new = load[[  -- (a chunk: only its loops may become regions)
  local i = ...
  local o = setmetatable({}, nil)
  o.x = i; o.y = 2; o.z = 3; o.w = 4
  if i > 105 then o.life = 1 end
  return o]]
local all = {}
for i = 1, 500 do all[i] = new(i) end
for i = 1, 500 do all[i] = false end
collectgarbage(); collectgarbage("stop")
local n = collectgarbage("count")
for i = 1, 500 do all[i] = new(-i) end
print((collectgarbage("count") - n) * 1024 / 500 < 200)
