-- A field that comes and goes in some tables, with collections in between: each table counts
-- once for the fields that the next ones get at once ('latekey'), as else those that never
-- have this field list the others in another order.  (Which names collide depends on the seed)
local function order(t)
  local s = {}
  for k in next, t do s[#s + 1] = k end
  return table.concat(s, " ")
end
local bad = 0
for k = 1, 40 do
  local f = load((([[local n, order, w = ...
    local bad = 0
    for i = 1, n do
      local o = {aK = 1, bK = 2, cK = 3}
      if i % 6 == 0 then
        for r = 1, 9 do o.xK = 1 o.xK = nil collectgarbage() end
      elseif i > n // 2 then
        o.dK = 1 o.eK = 2 o.fK = 3
        if order(o) ~= w then bad = bad + 1 end
      end
    end
    return bad]]):gsub("K", k)))
  local o = load((("return {aK = 1, bK = 2, cK = 3}"):gsub("K", k)))()
  for i, v in ipairs{"d", "e", "f"} do rawset(o, v .. k, i) end
  bad = bad + f(110, order, order(o))
end
print(bad)
