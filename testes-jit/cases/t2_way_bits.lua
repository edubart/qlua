-- Numbers that are integers and floats by turns as operands of bit operations:
-- the ways part, and the float's has the slow path of the operation only.
local N = 400

do  -- bit operations: a float with an integer value, then one without
  local f = {}
  for i = 1, 64 do f[i] = i % 4 == 0 and i * 1.0 or i end
  local function bits (n)
    local s, x = 0, 1.0
    for _ = 1, n do
      for i = 1, 64 do
        local v = f[i]
        s = s + (v & 7) + (v ~ i) + (v << 2) + (3 | v) + (~v & 1)
        x = x * 0.5 + 1
      end
    end
    return s, x
  end
  print(bits(N))
  f[40] = 2^53; print(bits(N))
  f[40] = 0.5; print(pcall(bits, 1))
  f[40] = "12"; print(pcall(bits, 2))
  f[40] = 1e300; print(pcall(bits, 1))
end
