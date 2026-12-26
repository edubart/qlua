-- t2.val.wayopen: a recursive call whose last argument is a call, so that the end of the
-- arguments counts, and of which only the short way out is inlined
local function f (n, amount)
  if n.last then return amount end
  while n.cursor <= #n.edges do
    local e = n.edges[n.cursor]
    if e.cap > 0 then
      local sent = f(e.to, math.min(amount, e.cap))
      if sent > 0 then return sent end
    end
    n.cursor = n.cursor + 1
  end
  return 0
end
local n = {} for i = 1, 6 do n[i] = {cursor = 1, edges = {}, last = i == 6} end
for i = 1, 5 do n[i].edges[1] = {cap = i, to = n[i + 1]} end
local t = 0 for r = 1, 600 do for i = 1, 6 do n[i].cursor = 1 end t = t + f(n[1], 5) end print(t)
