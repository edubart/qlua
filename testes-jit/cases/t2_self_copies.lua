-- Regions: a SELF writes two slots; a copy of the second one in the first one
-- must not become the source of a third ('memop').  Only the self-check of
-- regions sees it: the third is a dead slot.  (Older than '__index' functions.)
local M = {}; M.__index = M
function M.next (a, b, c) return a.nx end
function M.me (a, b) local x, y, t = b, b, a; return t end
local a = setmetatable({v = 1}, M); a.nx = a
local function f (p, q)
  local x, y = p, q
  local s = 0
  for i = 1, 9 do
    local r = p:me(q):next(p, s % 3)
    if r == p then s = s + i * 2 end
    s = s + 1
  end
  return s
end
for it = 1, 60 do print(f(a, a)) end
