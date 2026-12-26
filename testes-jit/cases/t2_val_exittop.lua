-- An exit that makes several tables, while an allocation fails and a collection runs in
-- it: the fields of those that come later must stay.  Only the build of
-- ltests can let an allocation fail.
local src = [[
local MT = ...; MT.__index = MT
function MT.bump (s, i, q)
  local o = {s.a, {i}}; s.a = s.a + 1
  if i % 5 == 2 then q[1] = o; q[2] = s end
  return o[1] + o[2][1] + s.a
end
return function (n, k, q)
  local s = 0
  for i = 1, n do
    local a = setmetatable({a = i, b = {k}}, MT)
    s = s + a:bump(i, q) + a.b[1]
  end
  return s
end]]
local bad = 0
for m = 1, 24 do
  local f = load(src)({})
  for k = 1, 2 do f(40, k, {}) end
  if T then T.allocfailhist((("."):rep(m) .. "f"):rep(400)) end
  local ok, s = pcall(f, 40, 3, {})
  if T then T.allocfailhist("") end
  if s ~= 2620 then bad = bad + 1 end
end
print(bad)
