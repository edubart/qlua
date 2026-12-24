-- '#t' of random tables that grow, shrink and have holes, with an array part,
-- without one and with more items in the hash part, is a border (LEN in
-- ljit_s_table.c; t1.len.*).  (Which one, for a table with holes, depends on the
-- state's seed)
math.randomseed(7)
local r = math.random
local function len(t) local n; for i = 1, 3 do n = #t end return n end
local bad = 0
for case = 1, 400 do
  local t, k = {}, r(0, 12)
  if r(4) == 1 then t = {table.unpack({1, 2, 3, 4, 5, 6, 7, 8, 9}, 1, k)}
  elseif r(3) == 1 then t = {1, 2, 3, r(2) == 1 and 4 or nil, [1000] = r(2)}
  else for i = 1, k do t[i] = i end end
  for op = 1, 60 do
    local o = r(9)
    if o <= 3 then t[#t + 1] = op
    elseif o <= 6 then local n = #t; if n > 0 then t[n] = nil end
    elseif o == 7 then t[r(1, 12)] = nil
    elseif o == 8 then t[r(1, 14)] = op
    elseif r(3) == 1 then t[1000 + r(3)] = r(2) == 1 and 1 or nil end
    local n = len(t)
    if (n > 0 and t[n] == nil) or t[n + 1] ~= nil then bad = bad + 1 end
  end
end
print("not a border:", bad)
