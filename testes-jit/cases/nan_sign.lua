-- NaN sign and payload through every arithmetic form; run by diff.sh and
-- stockdiff.sh.  With two NaN operands x86 returns the FIRST operand's NaN
-- (sign and payload); stock Lua keeps the C operand order, so every engine
-- (interpreter, tier 1, tier 2 incl. its reversed and spilled forms) must
-- too.  Results are printed as raw bits, so a swapped operand order shows.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function bits (x)
  return (string.pack("<d", x):reverse():gsub(".", function (c)
    return string.format("%02x", c:byte()) end))
end
local function mk (s) return (string.unpack("<d", s)) end

local PN = mk("\1\0\0\0\0\0\xf8\x7f")     -- +qNaN, payload 1
local NN = mk("\2\0\0\0\0\0\xf8\xff")     -- -qNaN, payload 2
local SN = mk("\3\0\0\0\0\0\xf0\x7f")     -- +sNaN, payload 3
local DN = 0/0                            -- the machine's default NaN
local MN = -(0/0)
local V = {PN, NN, SN, DN, MN, 1.5, -0.0, 3, math.huge}

-- register-register forms (OP_ADD ... OP_POW), interpreter and tier 1
case("nan.rr", function ()
  local out = {}
  for i = 1, #V do
    for j = 1, #V do
      local a, b = V[i], V[j]
      out[#out + 1] = table.concat({bits(a + b), bits(b + a), bits(a * b),
        bits(b * a), bits(a - b), bits(b - a), bits(a / b), bits(b / a),
        bits(a % b), bits(a ^ b), bits(a // b)}, ",")
    end
  end
  return table.concat(out, ";")
end)

-- constant and immediate operands (ADDK, ADDI, MULK, ... and the swapped
-- constant-first forms), unary minus
case("nan.k", function ()
  local out = {}
  for i = 1, #V do
    local a = V[i]
    out[#out + 1] = table.concat({bits(a + 1), bits(1 + a), bits(a + 2.5),
      bits(2.5 + a), bits(a * 3), bits(3 * a), bits(a * 0.5), bits(0.5 * a),
      bits(a - 1), bits(1 - a), bits(a - 0.5), bits(0.5 - a), bits(a / 2),
      bits(2 / a), bits(a % 2.5), bits(a ^ 2), bits(2 ^ a), bits(a // 2),
      bits(-a), bits(-(-a))}, ",")
  end
  return table.concat(out, ";")
end)

-- tier 2: float registers in a numeric loop; 'x = y op x' puts the right
-- operand in the destination register (reversed forms radd/rsub/rmul/rdiv)
local function t2regs (a, b, n)
  local r1, r2, r3, r4, r5, r6, r7, r8 = 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
  for i = 1, n do
    r1 = a + b; r2 = b + a; r3 = a * b; r4 = b * a
    r5 = a - b; r6 = b - a; r7 = a / b; r8 = b / a
  end
  local x1, x2, x3, x4 = b, b, b, b
  for i = 1, n do
    x1 = a + x1; x2 = a * x2; x3 = a - x3; x4 = a / x4
  end
  local y1, y2, y3, y4 = a, a, a, a
  for i = 1, n do
    y1 = y1 + b; y2 = y2 * b; y3 = y3 - b; y4 = y4 / b
  end
  return table.concat({bits(r1), bits(r2), bits(r3), bits(r4), bits(r5),
    bits(r6), bits(r7), bits(r8), bits(x1), bits(x2), bits(x3), bits(x4),
    bits(y1), bits(y2), bits(y3), bits(y4)}, ",")
end

-- tier 2 with more float values than registers (spilled '_m' operands)
local function t2spill (a, b, n)
  local c1, c2, c3, c4, c5, c6 = a, b, a, b, a, b
  local d1, d2, d3, d4, d5, d6 = b, a, b, a, b, a
  for i = 1, n do
    d1 = c1 + d1; d2 = c2 * d2; d3 = c3 - d3; d4 = c4 / d4
    d5 = d5 + c5; d6 = d6 * c6
    c1 = d2 + c1; c2 = d1 * c2; c3 = c3 + d3; c4 = c4 * d4
    c5 = d6 + c5; c6 = d5 * c6
  end
  return table.concat({bits(c1), bits(c2), bits(c3), bits(c4), bits(c5),
    bits(c6), bits(d1), bits(d2), bits(d3), bits(d4), bits(d5), bits(d6)},
    ",")
end

-- tier 2, integer and float mixed (the integer operand is converted)
local function t2mixed (a, n)
  local s, t, u = a, a, a
  for i = 1, n do
    s = i + s; t = t * i; u = i - u
  end
  return table.concat({bits(s), bits(t), bits(u)}, ",")
end

for _, f in ipairs{t2regs, t2spill} do
  case("nan.t2", function ()
    local out = {}
    for i = 1, #V do
      for j = 1, #V do
        out[#out + 1] = f(V[i], V[j], 3)
      end
    end
    return table.concat(out, ";")
  end)
end

case("nan.t2mixed", function ()
  local out = {}
  for i = 1, #V do out[#out + 1] = t2mixed(V[i], 3) end
  return table.concat(out, ";")
end)

-- the printed form of signed NaNs
case("nan.print", function ()
  local p, n = -(0/0), 0/0
  return tostring(p + n), tostring(n + p), tostring(p * n), tostring(n * p),
    string.format("%.1f %.1f", p - n, n / p)
end)
