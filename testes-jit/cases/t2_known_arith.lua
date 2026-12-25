-- '/', '%', '//' and '^' of floats with numbers known when a loop is compiled:
-- a power of 2 as divisor (t2_fcallp), as a constant, in a slot or an outer
-- variable ('samediv'); and powers and quotients of known numbers ('divisor')
local huge, tiny = math.huge, 0x1p-1074
local vals = {
  0.0, -0.0, 1.0, -1.0, 3.0, -3.0, 0.1, -0.1, 255.5, -255.5, 256.0, -256.0, 8191.0,
  8192.0, -8192.0, 24576.0, 1e15, -1e15, 2^53 + 2, 1e300, -1e300, 1.7976931348623157e308,
  0x1p1023, tiny, -tiny, 3 * tiny, -3 * tiny, 0x1p-1022, -0x1p-1022,
  0x1.fffffffffffffp-1022, 1 - 0x1p-53, -(1 - 0x1p-53), huge, -huge, huge - huge
}
local function show (x)
  return x ~= x and "nan" or math.type(x) == "integer" and x or ("%.17g"):format(x)
end
local function all (f, name)
  for i = 1, 80 do f(5.5 + i, 3) end
  local line = {name}
  for i = 1, #vals do
    local m, q, d = f(vals[i], 5)
    line[#line + 1] = show(m) .. " " .. show(q) .. " " .. show(d)
  end
  print(table.concat(line, ","))
end

local code = [[
  local D, set = %s
  return function (x, n)
    local m, q, d = 0.0, 0.0, 0.0
    for i = 1, n do m = x %% D; q = x // D; d = x / D end
    return m, q, d
  end, function (v) D = v end]]
for _, k in ipairs{"1", "2", "0.5", "256", "8192.0", "-4", "0x1p-1022", "0x1p1023", "0x1p-1074",
                   "0x1p62", "7", "1/0", "0.0"} do
  all(load((code:gsub("([%%/]+) D", "%1 " .. k):format("0")))(), "constant " .. k)
  local f, set = load(code:format(k))()
  all(f, "outer " .. k)
  for _, v in ipairs{8192, 4, 1000, 8192.0, -2, 0, 1 << 62, (1 << 53) + 1} do  -- another one
    set(v); all(f, "then " .. v)
  end
end

-- integers divided by an outer variable
local E = 64
local function ints (n)
  local s = 0
  for i = 1, n do s = s + i / E + (i + 0.5) % E - (i - 7.0) // E end
  return s
end
print(ints(500)); E = 7; print(ints(500)); E = 128; print(ints(500))

-- a rotation without bit operators: its second argument is a constant, or not
local function rotate (a, bits)
  local power = 2 ^ bits
  local inverse = 0x100000000 / power
  local low = a % inverse
  return low * power + (a - low) / inverse, power, inverse
end
local function rotations (a, n)
  local s, p, q, t = 0.0, 0, 0, {}
  for i = 1, n do
    local b, c, d, e
    b, p, q = rotate(a, 5); s = s + p * q
    c, p, q = rotate(b, 0); s = s + p * q
    d, p, q = rotate(c, 30.0); s = s + p * q
    e, p, q = rotate(d, -3); s = s + p + q
    e, p, q = rotate(d, 1100); s = s + (p == huge and q or 1)
    e, p, q = rotate(d, i % 32); s = s + p * q
    a = (d + e) % 0x100000000
    t[i % 3 + 1] = p
  end
  return show(a), show(s), show(p), show(q), show(t[1]), show(t[2]), show(t[3])
end
print(rotations(12345, 400)); print(rotations(0.0, 400)); print(rotations(4294967295.0, 400))

-- types of the results; signs; what is known differs between the ways, or turns
local function ways (n, x)
  local s, u, v, w, z = 0.0
  for i = 1, n do
    local a, b, c = 6, 3, 2.0
    u = a / b; v = c ^ b; w = v / u
    z = a // b + a % b
    local d = 4
    if i % 3 == 0 then d = 8 elseif i % 7 == 0 then d = -c end
    s = s + x / d + x % d + u ^ 2 + (x / v) % w
    a = a / 2; b = b + i; c = a / b
    s = s + x / a + c + 1 / c
  end
  return math.type(u), math.type(v), math.type(w), math.type(z), u, v, w, z, show(s)
end
print(ways(400, 77.5)); print(ways(400, -0.0))

local function turns (n)
  local d, p, s = 1, 2, 0.0
  for i = 1, n do
    s = s + 1000.5 % d + 3 / d + p ^ 2 + 2 ^ p
    d = d * 2; p = 3
    if d > 1000 then d = 1; p = 2 end
  end
  return s
end
print(turns(500))

-- a quotient of constants that are not > 0, for math.floor
local floor = math.floor
local function quot (q) return floor(q / 1023) + floor(q / 8) end
local function quots (n)
  local s = 0
  for i = 1, n do s = s + quot(-1) + quot(0) + quot(5000) + quot(-2.5) end
  return s
end
for r = 1, 30 do quots(20) end
print(quots(20))
