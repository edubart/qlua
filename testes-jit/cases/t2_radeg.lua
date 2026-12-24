-- math.rad and math.deg in regions are products with a constant
local rad, deg = math.rad, math.deg
local fmt = string.format

local function f (t, n)
  local s = 0.0
  for i = 1, n do
    local a, b = rad(t[i]), math.deg(t[i])
    s = s + a + deg(a) - b / 3 + rad(i)   -- (an integer argument too)
  end
  return s
end

local fl, mix = {}, {}
for i = 1, 200 do
  fl[i] = i * 1.7 - 90
  mix[i] = i % 3 == 0 and i or i / 4
end
for r = 1, 12 do
  print(fmt("%a %a", f(fl, 200), f(mix, 200)))
end
for _, x in ipairs{0.0, -0.0, 1/0, 1e308, 5e-324} do
  fl[150] = x
  print(fmt("%.14g", f(fl, 200)), fmt("%a %a", rad(x), deg(x)))
end
fl[150] = "90"                          -- a string is a number as well
print(fmt("%a", f(fl, 200)))
fl[150] = {}
print(pcall(f, fl, 200))
fl[150] = 1
rad = function (x) return x + 1 end     -- another function in the variable
print(fmt("%a", f(fl, 200)))
