-- '#' of tables that regions have in registers (tm_len, 'lowlen'): after
-- pushes and pops, full and empty arrays, items in the hash part, holes, as
-- the limit of a loop, floats that live across it, a late '__len' or string
-- decide: rejected 0;
local function show (...) print(...) end

local function stack (t, n)  -- pushes and pops, to empty and back
  local s = 0
  for i = 1, n do
    if i % 16 < 9 then t[#t + 1] = i else s = s + t[#t]; t[#t] = nil end
    s = s + #t
  end
  return s, #t
end
show(stack({}, 3000)); show(stack({1, 2, 3}, 3000))

local function floats (t, x, n)  -- all float registers, and the generic way
  local a, b, c, d, e, f, g = x, x + 1, x + 2, x + 3, x + 4, x + 5, x + 6
  for i = 1, n do
    a = a + b * 0.5; b = b * 0.5 + c; c = c * 0.25 + d; d = d * 0.5 + e
    if i % 3 == 0 then t[#t] = nil; t[#t] = nil; t[#t] = nil end
    if i % 7 == 0 then t[1] = nil; for k = 1, 9 do t[k] = k end end
    e = e * 0.5 + f; f = f * 0.5 + g; g = (g + #t) * 0.5; a = a * 0.5
  end
  return a, b, c, d, e, f, g, #t
end
show(floats({1, 2, 3, 4, 5, 6, 7}, 0.5, 2000))

local function limits (rows, n)  -- the limit of a loop, that slot being a float before
  local s = 0.0
  for i = 1, n do
    local r = rows[i % #rows + 1]
    do local x, y, z = i * 0.5, i * 0.25, i * 0.125; s = s + x + y + z end
    for k = 1, #r do s = s + r[k] end
    for k = #r, 1, -1 do s = s - r[k] * 0.5 end
  end
  return s
end
show(limits({{1, 2, 3}, {}, {4.5, 5}, {x = 1}}, 2000))

local function kinds (list, n)  -- arrays that go on in the hash part, or lie there
  local s = 0
  for i = 1, n do local t = list[i % #list + 1]; s = s + #t * i + (t[1] or 0) end
  return s
end
local h, g = {1, 2, 3, 4}, {}
h[5] = 5; h[6] = 6; g[3] = 3; g[2] = 2; g[1] = 1
local hole = {1, 2, 3, 4, 5, 6, 7, 8}; hole[4] = nil; hole[8] = nil
local list = {h, g, hole, {}, {n = 1}, setmetatable({1, 2}, {}), {1, nil, 3}, {nil, 2}}
show(kinds(list, 4000))
list[2] = setmetatable({5}, {__len = function () return 40 end}); show(kinds(list, 400))
list[3] = "text"; show(pcall(kinds, list, 400))
list[3] = 12; show((pcall(kinds, list, 400)))

local function own (t, n)  -- its result where the table was
  local s = 0
  for _ = 1, n do local v = t; s = s + #v; v = #v; s = s + v; t[#t + 1] = v end
  return s
end
show(own({}, 1000))
