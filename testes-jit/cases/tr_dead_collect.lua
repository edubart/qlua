-- tier 2, 'liveness': a value in a slot that no code reads again is not collected
-- earlier than in stock Lua, where the slot still holds it
local function f (n, t, w)
  local r
  local function gc () r = nil; collectgarbage() end
  local s, alive = 0, 0
  for i = 1, n do
    local a = i * 3 + s % 7
    s = (s + a * a - i) % 1000003
    s = (s * 5 + a * i) % 1000003
    r = t[i]; t[i] = false
    s = s + r.x
    local q = 1, r, gc()
    if w[i] then alive = alive + 1 end
    s = s + q
  end
  return s, alive
end
for _ = 1, 3 do
  local t, w = {}, setmetatable({}, {__mode = "v"})
  for i = 1, 100 do t[i] = {x = 1, y = 2}; w[i] = t[i] end
  print(f(100, t, w))
end
local function g (n, t, w)    -- stripped: a local variable in scope
  local s, alive = 0, 0
  for i = 1, n do
    local r = t[i]
    local a = i * 3 + s % 7
    s = (s + a * a - i) % 1000003
    s = s + r.x * r.y + r.x * 3 + r.y + r.x + r.y * r.y
    s = s + r.x * r.y + r.x * 3 + r.y + r.x + r.y * r.y
    t[i] = false
    collectgarbage()
    if w[i] then alive = alive + 1 end
  end
  return s, alive
end
g = load(string.dump(g, true))  -- (its variables have no names)
for _ = 1, 3 do
  local t, w = {}, setmetatable({}, {__mode = "v"})
  for i = 1, 100 do t[i] = {x = 1, y = 2}; w[i] = t[i] end
  print(g(100, t, w))
end
