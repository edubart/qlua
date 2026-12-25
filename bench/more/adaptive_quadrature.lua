--@ numeric small=10
-- Numerical integration of functions given as arguments: recursive adaptive
-- Simpson, Romberg, and double integrals built from the one-dimensional rule.
-- N is the number of values taken by the parameter; answers are known in closed form.

local steps = tonumber(arg and arg[1]) or 1500

local sin, cos, exp, log, sqrt, pi = math.sin, math.cos, math.exp, math.log, math.sqrt, math.pi

local function refine(f, a, fa, b, fb, m, fm, whole, eps, depth)
  local lm, rm = (a + m) / 2, (m + b) / 2
  local flm, frm = f(lm), f(rm)
  local left = (m - a) / 6 * (fa + 4 * flm + fm)
  local right = (b - m) / 6 * (fm + 4 * frm + fb)
  local delta = left + right - whole
  if depth <= 0 or math.abs(delta) <= 15 * eps then
    return left + right + delta / 15
  end
  return refine(f, a, fa, m, fm, lm, flm, left, eps / 2, depth - 1)
       + refine(f, m, fm, b, fb, rm, frm, right, eps / 2, depth - 1)
end

local function adaptive(f, a, b, eps)
  local m = (a + b) / 2
  local fa, fb, fm = f(a), f(b), f(m)
  return refine(f, a, fa, b, fb, m, fm, (b - a) / 6 * (fa + 4 * fm + fb), eps, 40)
end

local function romberg(f, a, b, eps)
  local h = b - a
  local previous = { h / 2 * (f(a) + f(b)) }
  local n = 1
  for k = 2, 22 do
    h = h / 2
    local sum = 0
    for i = 1, n do sum = sum + f(a + (2 * i - 1) * h) end
    n = n * 2
    local row = { previous[1] / 2 + h * sum }
    local power = 1
    for j = 2, k do
      power = power * 4
      row[j] = row[j - 1] + (row[j - 1] - previous[j - 1]) / (power - 1)
    end
    if k > 5 and math.abs(row[k] - previous[k - 1]) < eps then return row[k] end
    previous = row
  end
  return previous[#previous]
end

-- Integral of f(x, y) for x in a..b and y between the curves low(x) and high(x).
local function double(f, a, b, low, high, eps)
  return adaptive(function(x)
    return adaptive(function(y) return f(x, y) end, low(x), high(x), eps)
  end, a, b, eps)
end

local function counted(f)
  local calls = 0
  return function(x)
    calls = calls + 1
    return f(x)
  end, function() return calls end
end

-- name, function, bounds and exact value of a few integrals with a parameter k
local function integrals(k)
  local e, u, w = exp(-2 * pi), k + 1, 2 * k / (k + 1)
  return {
    { "x^3 - 2x + 1", function(x) return x * x * x - 2 * x + 1 end, 0, k, k ^ 4 / 4 - k * k + k },
    { "exp(-x) sin kx", function(x) return exp(-x) * sin(k * x) end, 0, 2 * pi,
      (k - e * (k * cos(2 * pi * k) + sin(2 * pi * k))) / (1 + k * k) },
    { "1 / (1 + k^2 x^2)", function(x) return 1 / (1 + k * k * x * x) end, -1, 1, 2 / k * math.atan(k) },
    { "x log x", function(x) return x * log(x) end, 1, u, u * u / 2 * log(u) - u * u / 4 + 0.25 },
    { "cos(x)^2", function(x) local c = cos(x) return c * c end, 0, u, u / 2 + sin(2 * u) / 4 },
    { "sqrt(4 - x^2)", function(x) return sqrt(4 - x * x) end, 0, w, w / 2 * sqrt(4 - w * w) + 2 * math.asin(w / 2) },
  }
end

local function check(name, got, want, tolerance)
  if math.abs(got - want) > tolerance then
    error(string.format("%s: got %.12f instead of %.12f", name, got, want))
  end
end

local total, evaluations, solved = 0, 0, 0
for step = 1, steps do
  local k = 1 + 3 * (step - 0.5) / steps
  for _, item in ipairs(integrals(k)) do
    local name, f, a, b, exact = item[1], item[2], item[3], item[4], item[5]
    local g, calls = counted(f)
    local simpson = adaptive(g, a, b, 1e-9)
    check(name, simpson, exact, 1e-7)
    local second = romberg(g, a, b, 1e-9)
    check(name, second, exact, 1e-7)
    total = total + simpson + second
    evaluations = evaluations + calls()
    solved = solved + 2
  end
end
print(string.format("%d single integrals, sum %.7f, evaluations %d", solved, total, evaluations))

local volume, mass = 0, 0
for step = 1, steps do
  local r = 1 + step / steps
  local eps = 1e-6
  -- a bell over a square, and the paraboloid r^2 - x^2 - y^2 over its disc's inner square
  local side = r / 2
  local bell = double(function(x, y) return exp(-x - y) end, 0, r,
    function() return 0 end, function() return r end, eps)
  check("bell", bell, (1 - exp(-r)) ^ 2, 1e-4)
  local bowl = double(function(x, y) return r * r - x * x - y * y + sin(3 * x) * y end, -side, side,
    function(x) return -side - x / 4 end, function(x) return side + x / 4 end, eps)
  -- inner bounds +-(side + x/4): integrate by hand, odd terms in y and x vanish
  local s = side
  local by_hand = 4 * r * r * s * s - 4 * s ^ 4 / 3 - (2 / 3) * (2 * s ^ 4 + 2 * s * s ^ 3 / 16)
  check("bowl", bowl, by_hand, 1e-4)
  volume, mass = volume + bell, mass + bowl
end
print(string.format("double integrals %.5f %.5f", volume, mass))
