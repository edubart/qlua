-- tier 2: a region that makes tables only at its exits needs a CallInfo as inlined
-- calls do; without one it makes one, or it would leave at every entry
-- (point t2.room.more; pinned: two entries, not one for each turn)
-- decide: entries 1;
local n = 0
for i = 1, 2000 do local t = {x = i, y = 1} n = n + t.x + t.y end
print(n)
