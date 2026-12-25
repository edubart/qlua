-- a key without a value whose name was collected: another name may have its
-- address, and must not get its node when that is no place of its own (then a
-- later key moves it, and it or others are lost, or a search never ends).  In even
-- rounds the names that go had themselves got nodes of others, so that a chain
-- of live fields can begin behind them
for r = 1, 10 do
  local tabs, addr = {}, {}
  for q = 1, 3000 do
    local t = {}
    local n, last = 10, 5
    if r % 2 == 0 then
      for i = -8, 0 do t["k" .. r .. q .. "_" .. i] = i end
      for i = -8, 0 do t["k" .. r .. q .. "_" .. i] = nil end
      n, last = 7, 4
    end
    for i = 1, n do t["k" .. r .. q .. "_" .. i] = i end
    for i = 1, last do
      local s = "k" .. r .. q .. "_" .. i
      addr[string.format("%p", s)] = q; t[s] = nil
    end
    tabs[q] = t
  end
  collectgarbage(); collectgarbage()
  local keep, lost = {}, 0
  for j = 1, 40000 do
    local s = "n" .. r .. "_" .. j
    keep[j] = s
    local q = addr[string.format("%p", s)]
    if q then
      local t, n = tabs[q], 0
      load("local t = ... ; t." .. s .. " = 77")(t)
      for m = 1, 6 do t["z" .. j .. "_" .. m] = m end
      for k, v in pairs(t) do if t[k] ~= v or k == s then n = n + 1 end end
      if t[s] ~= 77 or n ~= 1 then lost = lost + 1 end
    end
  end
  print("lost", lost)
end
