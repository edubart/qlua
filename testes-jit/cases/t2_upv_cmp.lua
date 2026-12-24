-- Comparisons with integers in more upvalues than there are registers: loaded
-- where they are compared ('cmpopnds'); and they become floats or other values.
local A, B, C, D, E, F, G, H = 1, 2, 3, 4, 5, 6, 7, 8
local lo, hi = 2, 6
local function run (t)
  local s, n = 0, 0
  for i = 1, #t do
    local op = t[i]
    if op == A then s = s + 1
    elseif op == B then s = s + n
    elseif C == op then n = n + 1
    elseif op == D then s = s - n
    elseif op ~= E and op ~= F then n = n + 2
    elseif op < G then s = s + 3 end
    if op <= lo or hi < op then n = n + 1 end
    if G == H then s = s + 100 end          -- both are upvalues
    if t[i % 8 + 1] == H then n = n - 1 end
    n = n % 1000; s = s % 100000
  end
  return s, n
end
local t = {}
for i = 1, 200 do t[i] = i * 7 % 9 end
local function show (...) print(...) end
for i = 1, 30 do run(t) end
show(run(t))
local set = {
  function () C = 3.0 end, function () H = "8" end, function () lo = 2.5 end,
  function () H = 7 end, function () hi = math.mininteger end, function () B = nil end,
  function () G = "x" end, function () C, lo, H, G = 4, 3, 8, 7 end,
}
for _, f in ipairs(set) do
  f()
  for i = 1, 10 do pcall(run, t) end
  show(pcall(run, t))
end
