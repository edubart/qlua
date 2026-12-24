-- What is known of a table ("it has an item at the key in slot k") goes with
-- the table to another name, but not if slot k is that name: it has the table
-- itself now, no integer.  Only the self-check of regions sees it.
-- (found by mode f203164618 in suite/lang/late-tables.lua; here f13 shows it)
local t = {}
local function f(r, n)
  for i = 1, n do
    t[#t + 1] = i      -- (the key: a temporary)
    r[#r + 1] = #t     -- (the same slot gets 't')
  end
  return #r
end
for k = 1, 40 do
  local r = {}
  print(k, f(r, 6), #t, r[1], r[6], t[#t])
  if k % 3 == 0 then t = {} end
end
