--@ numeric small=3
-- Elliptic curves y^2 = x^3 + ax + b over prime fields below 2^26: point
-- arithmetic, group orders by baby steps and giant steps in Hasse's interval,
-- and breaking a Diffie-Hellman exchange by a discrete logarithm.
-- N is the number of curves.

local curves = tonumber(arg and arg[1]) or 220

local seed = 86420
local function random(limit)
  seed = seed * 16807 % 2147483647
  return seed % limit
end

local function is_prime(n)
  if n % 2 == 0 then return n == 2 end
  for d = 3, math.floor(math.sqrt(n)), 2 do
    if n % d == 0 then return false end
  end
  return n > 1
end

local function inverse(a, p)
  local r0, r1, s0, s1 = p, a % p, 0, 1
  while r1 ~= 0 do
    local q = math.floor(r0 / r1)
    r0, r1 = r1, r0 - q * r1
    s0, s1 = s1, s0 - q * s1
  end
  if r0 ~= 1 then error("no inverse") end
  return s0 % p
end

local function power(base, e, p)
  local result = 1
  while e > 0 do
    if e % 2 == 1 then result = result * base % p end
    base = base * base % p
    e = math.floor(e / 2)
  end
  return result
end

-- Points are pairs of numbers x, y; the point at infinity is nil.
local function add(E, x1, y1, x2, y2)
  if not x1 then return x2, y2 end
  if not x2 then return x1, y1 end
  local p, slope = E.p, nil
  if x1 == x2 then
    if (y1 + y2) % p == 0 then return nil end
    slope = (3 * (x1 * x1 % p) + E.a) % p * inverse(2 * y1, p) % p
  else
    slope = (y2 - y1) % p * inverse(x2 - x1, p) % p
  end
  local x3 = (slope * slope - x1 - x2) % p
  return x3, (slope * ((x1 - x3) % p) - y1) % p
end

local function multiply(E, k, x, y)
  local rx, ry
  while k > 0 do
    if k % 2 == 1 then rx, ry = add(E, rx, ry, x, y) end
    x, y = add(E, x, y, x, y)
    k = math.floor(k / 2)
  end
  return rx, ry
end

local function random_point(E)
  local p = E.p
  while true do
    local x = random(p)
    local square = ((x * x % p + E.a) * x + E.b) % p
    -- p % 4 == 3, so this is the root if there is one
    local y = power(square, (p + 1) / 4, p)
    if y > 0 and y * y % p == square then return x, y end
  end
end

-- table from the x of i*P to i, for i = 1..m
local function baby_steps(E, m, px, py)
  local index = {}
  local x, y = px, py
  for i = 1, m do
    if not x then break end
    if not index[x] then index[x] = i end
    x, y = add(E, x, y, px, py)
  end
  return index
end

-- the k in low..high with k*P = Q, or nil; also whether it is the only one
local function logarithm(E, px, py, qx, qy, low, high)
  local m = math.ceil(math.sqrt((high - low + 1) / 2))
  local index = baby_steps(E, m, px, py)
  local gx, gy = multiply(E, 2 * m + 1, px, py)
  local sx, sy = multiply(E, low + m, px, py)
  local found, unique = nil, true
  local centre = low + m
  while centre - m <= high do
    -- Q = centre*P + j*P with |j| <= m ?
    local dx, dy = sx, sy
    if dy then dy = (-dy) % E.p end
    dx, dy = add(E, qx, qy, dx, dy)
    local j = dx and index[dx] or (not dx and 0)
    if j then
      for _, k in ipairs(j == 0 and { centre } or { centre - j, centre + j }) do
        local x, y = multiply(E, k, px, py)
        if k >= low and k <= high and x == qx and y == qy then
          if found then unique = false end
          found = found or k
        end
      end
    end
    sx, sy = add(E, sx, sy, gx, gy)
    centre = centre + 2 * m + 1
  end
  return found, unique
end

local function group_order(E)
  local p = E.p
  local spread = math.floor(2 * math.sqrt(p))
  for _ = 1, 10 do
    local x, y = random_point(E)
    local order, unique = logarithm(E, x, y, nil, nil, p + 1 - spread, p + 1 + spread)
    if not order then error("Hasse's theorem fails") end
    if unique then return order end
  end
end

local traces, prime_orders, unsettled, checksum = 0, 0, 0, 0
for _ = 1, curves do
  local p = 30000000 + random(30000000)
  while p % 4 ~= 3 or not is_prime(p) do p = p + 1 end
  local E = { p = p, a = 1 + random(p - 1), b = 1 + random(p - 1) }

  local order = group_order(E)
  if order then
    local x, y = random_point(E)
    if multiply(E, order, x, y) then error("wrong group order") end
    traces = traces + (p + 1 - order)
    if is_prime(order) then prime_orders = prime_orders + 1 end
    checksum = (checksum * 131 + order) % 1000000007
  else
    unsettled = unsettled + 1
  end

  -- Alice and Bob agree on a secret; Eve finds Alice's key from her public point
  local gx, gy = random_point(E)
  local alice, bob = 1 + random(1000000), 1 + random(1000000)
  local ax, ay = multiply(E, alice, gx, gy)
  local bx, by = multiply(E, bob, gx, gy)
  local secret, secret2 = multiply(E, alice, bx, by), multiply(E, bob, ax, ay)
  if secret ~= secret2 then error("keys differ") end
  local eve = logarithm(E, gx, gy, ax, ay, 1, 1000000)
  if not eve or multiply(E, eve, bx, by) ~= secret then error("Eve failed") end
  checksum = (checksum * 131 + (secret or 0) + eve) % 1000000007
end

print(string.format("%d curves, sum of traces %d, %d of prime order, %d unsettled",
  curves, traces, prime_orders, unsettled))
print(string.format("checksum %d", checksum))
