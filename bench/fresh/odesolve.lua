-- Adaptive Runge-Kutta (Dormand-Prince 5(4)) integrator for systems of
-- ordinary differential equations given as closures, with event detection.

local abs, max, min, sqrt = math.abs, math.max, math.min, math.sqrt

local A = {
  { 1/5 },
  { 3/40, 9/40 },
  { 44/45, -56/15, 32/9 },
  { 19372/6561, -25360/2187, 64448/6561, -212/729 },
  { 9017/3168, -355/33, 46732/5247, 49/176, -5103/18656 },
  { 35/384, 0, 500/1113, 125/192, -2187/6784, 11/84 },
}
local C = { 1/5, 3/10, 4/5, 8/9, 1, 1 }
local E = { 71/57600, 0, -71/16695, 71/1920, -17253/339200, 22/525, -1/40 }

-- y + h * sum(coefficients[i] * k[i])
local function combine(y, h, coefficients, k)
  local out = {}
  for i = 1, #y do
    local sum = 0
    for s = 1, #coefficients do sum = sum + coefficients[s] * k[s][i] end
    out[i] = y[i] + h * sum
  end
  return out
end

local function errorNorm(h, k, y, ynew, atol, rtol)
  local total = 0
  for i = 1, #y do
    local err = 0
    for s = 1, 7 do err = err + E[s] * k[s][i] end
    local scale = atol + rtol * max(abs(y[i]), abs(ynew[i]))
    total = total + (h * err / scale) ^ 2
  end
  return sqrt(total / #y)
end

local function solve(f, y, t0, t1, options)
  options = options or {}
  local atol, rtol = options.atol or 1e-8, options.rtol or 1e-8
  local onStep = options.onStep
  local t, h = t0, options.h0 or (t1 - t0) / 1000
  local stats = { accepted = 0, rejected = 0 }
  local k = { f(t, y) }
  while t < t1 do
    h = min(h, t1 - t)
    local ynew
    for s = 1, 6 do
      ynew = combine(y, h, A[s], k)
      k[s + 1] = f(t + C[s] * h, ynew)
    end
    local err = errorNorm(h, k, y, ynew, atol, rtol)
    if err <= 1 then
      if onStep then onStep(t, y, t + h, ynew) end
      t, y = t + h, ynew
      k[1] = k[7]     -- the last stage is the first of the next step
      stats.accepted = stats.accepted + 1
    else
      stats.rejected = stats.rejected + 1
    end
    local factor = err > 0 and 0.9 * err ^ -0.2 or 5
    h = h * min(5, max(0.2, factor))
  end
  return y, stats
end

-- Problems: each constructor returns the right-hand side as a closure

local function vanDerPol(mu)
  return function(_, y)
    return { y[2], mu * (1 - y[1] * y[1]) * y[2] - y[1] }
  end
end

local function dampedPendulum(length, damping)
  local w2 = 9.81 / length
  return function(_, y)
    return { y[2], -w2 * math.sin(y[1]) - damping * y[2] }
  end
end

local function predatorPrey(a, b, c, d)
  return function(_, y)
    local prey, predators = y[1], y[2]
    return { prey * (a - b * predators), predators * (d * prey - c) }
  end
end

-- Chain of coupled first-order reactions with a periodic feed
local function reactor(stages, rate)
  return function(t, y)
    local dy = {}
    local inflow = 1 + 0.5 * math.sin(t)
    for i = 1, stages do
      dy[i] = inflow - rate * y[i]
      inflow = rate * y[i]
    end
    return dy
  end
end

-- Returns an onStep callback counting upward zero crossings of component i,
-- and a function that gives the count and the last (interpolated) time
local function crossings(i)
  local count, last = 0, 0
  local function onStep(ta, ya, tb, yb)
    if ya[i] < 0 and yb[i] >= 0 then
      count = count + 1
      last = ta + (tb - ta) * ya[i] / (ya[i] - yb[i])
    end
  end
  return onStep, function() return count, last end
end

-- Sweep of parameters for each problem; averages of the final states
local N = tonumber(arg and arg[1]) or 34
local SPAN = 40
local steps, sums, names = 0, {}, { "vdp", "pendulum", "lotka", "reactor" }
local function run(name, f, y0, options)
  local y, stats = solve(f, y0, 0, SPAN, options)
  steps = steps + stats.accepted + stats.rejected
  sums[name] = (sums[name] or 0) + y[1] + 0.5 * y[2]
end

local onSwing, swings = crossings(1)
for i = 1, N do
  local p = i / N
  run("vdp", vanDerPol(1 + 2 * p), { 2, 0 })
  run("pendulum", dampedPendulum(1 + p, 0.05), { 1.2, 0 }, { onStep = onSwing })
  run("lotka", predatorPrey(1.1, 0.4, 0.4, 0.1), { 10 * p, 5 }, { rtol = 1e-9 })
  run("reactor", reactor(8, 1 + p), { 0, 0, 0, 0, 0, 0, 0, 0 })
end
local count, last = swings()
local out = {}
for i, name in ipairs(names) do out[i] = string.format("%s=%.5f", name, sums[name] / N) end
print(string.format("odesolve steps=%d swings=%d last=%.4f %s", steps, count, last, table.concat(out, " ")))
