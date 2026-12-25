-- Floats with few decimals to text (tried before the digits are made), and the
-- borders of that: three decimals, 1e12, 17 digits after two zeros.
local t = {0.5, 1.25, 0.125, 0.001, 0.0005, 2.0005, 0.1 + 0.2, 1/3, 1/300, 1/3000,
           123456789012.5, 999999999999.875, 999999999999.9995, 1e12 + 0.5, 0.0029999999999999997}
local function run (n)
  local s
  for i = 1, n do
    local x = t[i % #t + 1]
    s = tostring(x) .. "|" .. -x .. "|" .. x * 3
    if n < 16 then print(s, tonumber(tostring(x)) == x) end
  end
end
for i = 1, 40 do run(50) end
run(15)

-- '..' of long strings and a number that just fits into one step (240)
local function join (n, len)
  local l, s = ("x"):rep(len), 0
  for i = 1, n do s = s + #(l .. i % 10) + #(l .. i % 10 .. ";" .. i * 0.5) end
  return s
end
for _, len in ipairs{100, 119, 121, 230, 234, 237, 239, 240, 300} do
  for i = 1, 10 do join(50, len) end
  print(join(100, len))
end
