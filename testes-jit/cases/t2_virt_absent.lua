-- tier 2: keys that a table which is not created does not have are nil without creating it,
-- unless it has a metatable.
-- decide: entries 92; deopts 13;
local function area (o)
  local w, h = o.w or 2, o.h or 3
  if o.round then w = w + 1 end
  return w * h + (o[1] or 0) + (o[3] or 0.5)
end
local function late (n)  -- keys that come later, or never
  local s = 0
  for i = 1, n do
    local t = {x = i}
    if t.y == nil then s = s + 1 end
    t.y = i % 7
    if t.y == nil or t.z ~= nil then s = s - 1000 end
    s = s + t.x + t.y
  end
  return s
end
local index = {def = 5}
index.__index = index
local plain = {}
local function meta (n, mt)  -- the metatable's fields count
  local s = 0
  for i = 1, n do
    local t = setmetatable({x = i}, mt)
    s = s + t.x + (t.def or 1)
  end
  return s
end
local function out (n, f)  -- the table is created after such a read
  local s, last = 0
  for i = 1, n do
    local t = {a = i}
    local b = t.b
    if i % 97 == 0 then t[1] = b; last = f(t) end
    s = s + (b or t.a)
  end
  return s, last
end
local function keys (t) local n = 0; for k, v in pairs(t) do n = n + v end; return n, t.b end
local s = 0
for i = 1, 3000 do
  s = s + area{w = i} + area{h = 2, round = true} + area{} + area{i, 2, 3}
end
print(s, late(3000), meta(3000, index), meta(3000, plain))
print(out(3000, keys))
index.def = nil
print(meta(300, index))
