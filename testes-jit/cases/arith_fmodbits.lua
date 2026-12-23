-- float % is computed without 'fmod' where no step rounds (luaJ_h_nummod):
-- bit for bit what stock gives, in tier 1 and in regions
local inf, nan = 1/0, 0/0
local B52 = 4503599627370496.0
local function bits (x)
  if x ~= x then return 7 end   -- (the sign of a NaN: nan_sign.lua)
  return (string.unpack("<i8", string.pack("<d", x)))
end

-- typed loads and stores, all in registers; a constant on the right or left;
-- an integer operand on either side; operands of any type, in the slots
local function ff (a, b, n, r) for i = 1, n do r[i] = a[i] % b[i] end end
local function fi (a, b, n, r) for i = 1, n do r[i] = a[i] % b[i] end end
local function acc (a, b, n)       -- the result is an operand
  local x, y = 1e6 + 0.25, 0.0
  for i = 1, n do x = (x + a[i]) % b[i]; y = b[i] % (x + 1); x = x + y end
  return x, y
end
local consts = {"2", "2.0", "1.0", "0.5", "3", "-3", "0.1", "0", "0.0", "6.283185307179586",
  "360", "1e300", "4503599627370496", "4503599627370497", "9007199254740993", "5e-324"}
local withk, kwith = {}, {}
for i, c in ipairs(consts) do
  withk[i] = load("return function (a, n, r) for i = 1, n do r[i] = a[i] % " .. c .. " end end")()
  kwith[i] = load("return function (a, n, r) for i = 1, n do r[i] = " .. c .. " % a[i] end end")()
end

local seed = 42
local function rnd (n) seed = seed * 48271 % 2147483647; return seed % n end
local special = {0.0, -0.0, 1.0, -1.0, 2.0, 3.0, 5.0, 0.5, -0.5, 0.1, 0.3, 7.5, -7.5, 1e15, B52, B52 - 1,
  B52 - 0.5, B52 / 2 - 0.25, B52 * 2 - 1, B52 * 2, B52 * 2 + 2, -B52, 1e16 + 2, 1e300, -1e300, inf, -inf, nan,
  5e-324, 1.5e-323, 2^-1022, 2^-1022 - 5e-324, -5e-324, math.pi, 2 * math.pi, 9.223372036854775807e18, 1.8e19}
local fl = {}
for _, v in ipairs(special) do fl[#fl + 1] = v end
for _ = 1, 60 do
  fl[#fl + 1] = rnd(1000003) / 7
  fl[#fl + 1] = rnd(5003) + 0.0
  fl[#fl + 1] = -(rnd(9999) + 0.0)
  fl[#fl + 1] = (rnd(97) + 1) / 8
end
-- just below the multiples of a number: a quotient that is rounded up
for _, y in ipairs{3.0, 5.0, 7.0, 11.0, 49.0, 0.1, 0.7, 1.1, 1e-310} do
  for k = 1, 40 do
    local x = y * k
    fl[#fl + 1] = string.unpack("<d", string.pack("<i8", bits(x) - 1))
  end
end
local A, B, n = {}, {}, 0
for i = 1, #fl do
  for j = 1, #fl, i <= #special and 1 or 9 do
    n = n + 1; A[n] = fl[i]; B[n] = fl[(i + j) % #fl + 1]
  end
  for _, y in ipairs{3.0, 5.0, 7.0, 11.0, 49.0, 0.1, 0.7, 1.1, 1e-310, 10.0, 6.0} do
    n = n + 1; A[n] = fl[i]; B[n] = y
  end
end
local function sum (r, n)
  local h = 0
  for i = 1, n do h = h * 31 + bits(r[i]) end
  return h
end
local R = {}
for _ = 1, 3 do ff(A, B, n, R) end
print("float", n, sum(R, n))
local P, Q = {}, {}
for i = 1, 80 do P[i] = rnd(100000) / 8; Q[i] = (rnd(500) + 1) / (i % 3 == 0 and 7 or 1) end
print("acc", acc(P, Q, 80))
for i = 1, #consts do
  local m = #fl
  for _ = 1, 4 do withk[i](fl, m, R) end
  local h = sum(R, m)
  for _ = 1, 4 do kwith[i](fl, m, R) end
  print(consts[i], h, sum(R, m))
end
-- mixtures
local I = {}
for i, v in ipairs{0, 1, -1, 2, 3, 7, -7, 1 << 53, (1 << 53) + 1, math.maxinteger, math.mininteger, 1000003} do I[i] = v end
local X, Y = {}, {}
for _, v in ipairs(I) do
  for _, f in ipairs{0.5, 3.0, -3.0, 0.1, 1e10, inf, -0.0, 7.25, B52} do
    X[#X + 1] = v; Y[#Y + 1] = f
  end
end
for _ = 1, 40 do fi(X, Y, #X, R) end
print("int % float", sum(R, #X))
for _ = 1, 40 do fi(Y, X, #X, R) end
print("float % int", sum(R, #X))
for i = 1, #X, 2 do X[i], Y[i] = Y[i], X[i] end
for _ = 1, 40 do fi(X, Y, #X, R) end
print("mixed", sum(R, #X))
-- both sides from the same register, and a result that replaces an operand
local function same (n) local s = 0.0 for i = 1, n do local x = i + 0.5; s = s + x % x; x = x % 3; s = s + x; x = 7.5 % x; s = s + x end return s end
for _ = 1, 40 do same(100) end
print("same", same(100))
