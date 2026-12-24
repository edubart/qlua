-- comparisons with integer constants that do not fit in an instruction (EQK)
local function f (x)
  local r = 0
  if x == 100000 then r = r + 1 end
  if x ~= 100000 then r = r + 2 end
  if x == -70000 then r = r + 4 end
  while x ~= 100000 and r < 40 do r = r + 8 end
  return r
end
local vals = {100000, 100000.0, -70000, -70000.0, 99999, 100000.5, 0/0, "100000",
              true, 100000 + (1 << 32)}
for _ = 1, 300 do f(100000); f(5) end
for _ = 1, 3 do
  for i = 1, #vals do print(i, f(vals[i])) end
  print("nil", f(nil))
end
