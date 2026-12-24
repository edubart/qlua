-- Numbers that are integers and floats by turns: as operands of bit operations,
-- and in a function that several loops inline, where one learns it for all.
-- decide: compiled 30, rejected 0; entries 40; deopts 16;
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

do  -- the same items, read by one function inlined in many places
  local function at (t, i) return t[i] * 2 + t[1] end
  local t = {}
  for i = 1, 32 do t[i] = i % 3 == 0 and i + 0.5 or i end
  local function a (n) local s = 0 for _ = 1, n do for i = 1, 32 do s = s + at(t, i) end end return s end
  local function b (n) local s = 1.5 for _ = 1, n do for i = 32, 1, -1 do s = s * 0.5 + at(t, i) end end return s end
  local function c (n, u) local s, k = 0, 0 for _ = 1, n do for i = 1, 32 do k = k + 1 s = s + at(u, i) - k end end return s end
  print(a(N)); print(b(N)); print(c(N, t))
  local u = {}  -- (integers only, and the result is one)
  for i = 1, 32 do u[i] = i end
  print(c(N, u), math.type(c(1, u)))
  u[7] = "3"; print(c(2, u), math.type(c(1, u)))
  u[8] = false; print(pcall(c, 1, u))
end
