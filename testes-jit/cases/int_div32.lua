-- '//' and '%' of integers around the limits of 32 bits, where a shorter
-- division is used when both fit (JIT_FITS32, ljit_stencil.h)
local V = {0, 1, 2, 3, 7, 10, 65535, 65536, 0x7ffffffe, 0x7fffffff, 0x80000000,
  0x80000001, 0xfffffffe, 0xffffffff, 0x100000000, 0x100000001, 0x1ffffffff,
  1 << 53, math.maxinteger - 1, math.maxinteger}
local n = #V
for i = 1, n do V[#V + 1] = -V[i] end
V[#V + 1] = math.mininteger
local function run (a, bs)
  local s, t = 0, 0
  for r = 1, 3 do
    for i = 1, #bs do
      local b = bs[i]
      if b ~= 0 then
        s = s * 31 + a % b; t = t * 31 + a // b
        assert(a == (a // b) * b + a % b)
      end
    end
  end
  return s, t
end
for i = 1, #V do print(V[i], run(V[i], V)) end
