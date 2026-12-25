-- '%' and '//' of floats in regions, without a call (t2_fcallm, t2_fop_idiv):
-- quotients that were rounded up (t2.fmod.up) or are too large (t2.fmod.below),
-- multiples of the divisor by a value < 0 or -0.0 (t2.fmod.zero), 0 % 0
-- (t2.fmod.null), infinities, NaNs, subnormals, tiny operands < 0, divisors < 0
local huge, tiny = math.huge, 0x1p-1074
local vals = {
  0.0, -0.0, 1.0, -1.0, 2.0, -2.0, 3.0, -3.0, 0.1, -0.1, 0.3, -0.3, 0.7, -0.7,
  5.5, -5.5, 6.0, -6.0, 1e15, -1e15, 2^53, -2^53, 2^53 + 2, 1e16 / 3, -1e16 / 3,
  1e300, -1e300, 1e-300, -1e-300, 1.7976931348623157e308, tiny, -tiny,
  3 * tiny, -3 * tiny, 0x1p-1022, -0x1p-1022, 0x1.fffffffffffffp-1022,
  1 - 0x1p-53, 1 + 0x1p-52, 2 * math.pi, 360.0, huge, -huge, huge - huge
}

local function show (x) return x ~= x and "nan" or ("%.17g"):format(x) end

local function ops (a, b, n)
  local m, q, s, t = 0.0, 0.0, 0.0, 0.0
  for i = 1, n do
    m = a % b; q = a // b
    s = s + (m + 1.0); t = t + q * 0.5   -- (results used in registers)
  end
  return m, q, s, t
end

ops(5.5, 2.0, 300)
for i = 1, #vals do
  local line = {}
  for j = 1, #vals do
    local m, q, s, t = ops(vals[i], vals[j], 20)
    line[#line + 1] = show(m) .. " " .. show(q) .. " " .. show(s) .. " " .. show(t)
  end
  print(i, table.concat(line, ","))
end

-- divisors that are constants, and other values alive in registers
local function consts (x, d)
  local a, b, c, e, f, g = 0.0, 1.0, 2.0, 3.0, 4.0, 5.0
  for i = 1, 400 do
    x = x + d
    a = a + x % 1; b = b + x % 2.5; c = c + x % 0.1; e = e + x % -3.0
    f = f + x // 1; g = g + x // 0.1
    a, b = a + g * 1e-3, b - f * 1e-3
  end
  return show(a), show(b), show(c), show(e), show(f), show(g), show(x)
end
print(consts(0.5, 0.37)); print(consts(-7.0, 0.25)); print(consts(0.0, -0.1))
print(consts(2^53, 1.0)); print(consts(-0.0, -0.0))

-- one of the operands is an integer; the result replaces an operand
local function mixed (x, n)
  local a, i, c = x, 0, 0
  for k = 1, n do
    a = (a + 7.3) % 360; a = 720 % (a + 0.5); i = k % 2.5; c = c + i // 0.75
    if a % 2 == 0 then c = c + 1 end
  end
  return show(a), show(i), show(c)
end
print(mixed(0.0, 500)); print(mixed(-1e3, 500))

-- the divisor is an integer variable
local function intdiv (x, n)
  local a, b, c = 0.0, 0.0, 0.0
  for k = 1, n do
    x = x + 0.75; a = a + x // k; b = b + x % k; c = c + x // (k - n - 1)
  end
  return show(a), show(b), show(c)
end
print(intdiv(100.5, 500)); print(intdiv(-1e3, 500))
