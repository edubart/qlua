-- 'pairs' of a table that just got a metatable with '__pairs'
local M = {__pairs = 1}; M.__pairs = nil      -- the key stays, with nil
local W = {__pairs = function () return function () end end}
local function f (M)
  local t, n = {a = 1}, 0
  G = t
  for k in pairs(t) do n = n + 1 end
  setmetatable(t, M)
  for k in pairs(t) do n = n + 1 end
  return n
end
for i = 1, 200 do
  f(M)
  if i % 10 == 0 then io.write(f(W), " ") end
end
print(f(W))
