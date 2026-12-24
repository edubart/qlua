-- regions, items of arrays: what the cases tr_item_known and tr_item_sum do not see
local log = 0
getmetatable("").__newindex = function (_, k) log = log + k end
-- a constant stored into a table that is in its slot may go to the hash part:
-- the next store of a number there is no store into a known item of the array
-- (in the code: "a constant may go to the hash part")
local function hash (h, n, m)
  local s, t = 0, h
  for i = 100, n, 100 do
    if i == m then t = "x" end
    t[i] = 7
    if i == m then t = h else t[i] = i; s = s + t[i] end
  end
  return s
end
for r = 1, 40 do
  local h = {[100] = 1, [200] = 2, [300] = 3, [400] = 4, [500] = 5, [600] = 6}
  local s = hash(h, 600, r % 2 == 0 and 300 or 0)
  if r > 36 then print(s, h[100], h[200], h[300], h[400], h[500], h[600], log) end
end
-- a copy, in a lower slot, of a sum that is in no register and not in its slot
local function copy (t, n)
  local k, s = 0, 0
  for i = 1, n do
    local j = i + 1
    k = j
    s = s + t[k] + t[j]
    if s > 1000 then s = s - 1000 end
  end
  return s, k
end
local function mk (n, x) local t = {}; for i = 1, n do t[i] = i end; t[x] = "7"; return t end
for r = 1, 40 do copy(mk(20, 21), 15) end
for x = 1, 17 do print(x, copy(mk(20, x), 15)) end
print(pcall(copy, mk(12, 5), 15))
