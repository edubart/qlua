-- tier 2: a divisor that becomes 0 or -1 while a region runs.  (Division does
-- not trap on arm64 and riscv64: without its check, t2.idiv.zero, a region
-- goes on with a wrong number; t2_audit_ops, which relies on the trap of
-- amd64, does not notice there.)
local function q(a, n, d) local s = 0 for i = 1, 60 do s = s + a // (n + i * d) end return s end
local function m(a, n, d) local s = 0 for i = 1, 60 do s = s + a % (n + i * d) end return s end
for _, f in ipairs{q, m} do
  for _, a in ipairs{17, -17, math.mininteger, math.maxinteger} do
    print(f(a, 100, -1), f(a, -5, -1))
    print(f(a, -61, 1))           -- ends with -1
    print(pcall(f, a, 30, -1))    -- 0 in the middle
    print(pcall(f, a, -30, 1))
  end
end
