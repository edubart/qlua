local M, m = math.maxinteger, math.mininteger
local inits = {1, 0, -1, M, m, M-1, m+1, 1.5, -0.0, 0/0, 1e300, "2", "x", nil, 2^53, -2^63, 2^63}
local lims = {10, -10, M, m, 1.5, -1.5, 1e300, -1e300, math.huge, -math.huge, 0/0, "5", 2^63, -2^63, 2^53, m+1, M-1, nil, {}}
local steps = {1, -1, 2, -2, 0, M, m, 0.5, -0.5, 0.0, 0/0, "1", 3, -3, 2^62, 1e-300, math.huge}
local function run(i, l, s)
  local c, first, last = 0, nil, nil
  for x = i, l, s do
    c = c + 1
    if c == 1 then first = x end
    last = x
    if c > 30 then break end
  end
  return c, first, last, math.type(first)
end
for rep = 1, 2 do
for _, i in ipairs(inits) do for _, l in ipairs(lims) do for _, s in ipairs(steps) do
  local r = table.pack(pcall(run, i, l, s))
  if rep == 2 then print(tostring(i), tostring(l), tostring(s), table.unpack(r, 1, r.n)) end
end end end
end
-- with nils explicitly
for rep = 1, 3 do
print(pcall(run, nil, 1, 1), pcall(run, 1, nil, 1), pcall(run, 1, 1, nil))
end
