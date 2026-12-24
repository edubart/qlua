-- an inlined __index function whose known upvalue is read into another register than the item; late another function
local function make(up, other)
  return function(t, k) local m, n = up, other; local v = m[k]; return v or n[k] end
end
local function sum(X, from, n)
  local s = 0
  for i = from, n do local o = X[i]; s = s + o.a + o.b end
  return s
end
for late = 1, 3 do
  local up, other, X = {a = 1}, {a = 7, b = 2.5}, {}
  local mt = {__index = make(up, other)}
  for i = 1, 60 do X[i] = setmetatable({}, mt) end
  print(sum(X, 1, 40), sum(X, 1, 40))
  if late == 1 then mt.__index = make({b = 3}, {a = 4})
  elseif late == 2 then up.a, up.b = nil, 9
  else X[50] = setmetatable({a = 0.5}, {__index = function(_, k) return #k end}) end
  print(late, sum(X, 30, 60), sum(X, 41, 60), sum(X, 1, 60))
end
