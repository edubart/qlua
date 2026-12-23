--@ numeric small=1
-- Speed control of a DC motor: plant, PI controller with anti-windup, filter
-- of the tacho and load torque are closures; the gains are improved by a
-- pattern search on the integral of time * |error|.
-- Check: with integral action the speed settles on the set point whatever
-- the load, and the current is then (b*w + load)/Kt.

local N = tonumber(arg and arg[1]) or 180     -- a third of the evaluations of the search

local function clamp(x, lo, hi)
  if x < lo then return lo elseif x > hi then return hi end
  return x
end

-- classic Runge-Kutta step for a pair of equations
local function rk4(f, x, y, u, h)
  local ax, ay = f(x, y, u)
  local bx, by = f(x + h / 2 * ax, y + h / 2 * ay, u)
  local cx, cy = f(x + h / 2 * bx, y + h / 2 * by, u)
  local dx, dy = f(x + h * cx, y + h * cy, u)
  return x + h / 6 * (ax + 2 * bx + 2 * cx + dx),
         y + h / 6 * (ay + 2 * by + 2 * cy + dy)
end

local motor = { R = 1.2, L = 0.004, Kt = 0.08, Ke = 0.08, J = 4e-4, b = 1e-4 }

local function makeMotor(p, load)
  local i, w, t = 0, 0, 0
  local function deriv(i, w, volts)
    return (volts - p.R * i - p.Ke * w) / p.L,
           (p.Kt * i - p.b * w - load(t)) / p.J
  end
  return function(volts, h)
    i, w = rk4(deriv, i, w, volts, h)
    t = t + h
    return w, i
  end
end

local function makePI(kp, ki, limit)
  local integral = 0
  return function(err, h)
    local u = kp * err + integral
    local out = clamp(u, -limit, limit)
    if u == out or err * u < 0 then
      integral = integral + ki * err * h
    end
    return out
  end
end

local function makeFilter(tau)
  local y = 0
  return function(x, h)
    y = y + (x - y) * h / (tau + h)
    return y
  end
end

local function stepLoad(t0, torque)
  return function(t) return t < t0 and 0 or torque end
end

local SETPOINT, TEND, H = 150, 0.6, 2e-4

local function simulate(kp, ki)
  local plant = makeMotor(motor, stepLoad(0.3, 0.12))
  local control = makePI(kp, ki, 24)
  local tacho = makeFilter(0.002)
  local w, i, measured = 0, 0, 0
  local cost, peak = 0, 0
  for n = 1, math.floor(TEND / H + 0.5) do
    local volts = control(SETPOINT - measured, H)
    w, i = plant(volts, H)
    measured = tacho(w, H)
    local t = n * H
    if t > 0.3 then t = t - 0.3 end
    cost = cost + t * math.abs(SETPOINT - w) * H
    if w > peak then peak = w end
  end
  return cost, w, i, peak
end

-- minimise f(x, y) over positive x, y with multiplicative steps
local function patternSearch(f, x, y, evals)
  local best = f(x, y)
  local factor = 1.6
  local moves = {
    function(a, b, s) return a * s, b end,
    function(a, b, s) return a / s, b end,
    function(a, b, s) return a, b * s end,
    function(a, b, s) return a, b / s end,
  }
  local used = 1
  while used < evals do
    local improved = false
    for _, move in ipairs(moves) do
      local nx, ny = move(x, y, factor)
      local c = f(nx, ny)
      used = used + 1
      if c < best then
        best, x, y, improved = c, nx, ny, true
        break
      end
    end
    if not improved then factor = math.sqrt(factor) end
  end
  return x, y, best
end

local start = simulate(0.05, 1)
local kp, ki, best = patternSearch(function(p, i) return (simulate(p, i)) end, 0.05, 1, N * 3)
local _, w, i, peak = simulate(kp, ki)

assert(best < start)
if N >= 20 then
  assert(math.abs(w - SETPOINT) < 0.05, "did not settle")
  assert(math.abs(i - (motor.b * SETPOINT + 0.12) / motor.Kt) < 0.02, "wrong current")
end
print(string.format("motor_tuning kp=%.6f ki=%.5f cost=%.7f start=%.7f speed=%.5f amps=%.5f peak=%.4f",
  kp, ki, best, start, w, i, peak))
