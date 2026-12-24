-- Regions: functions with a branch that did not run so far (a message, a log,
-- a helper, 'error' as a local) are inlined; then the branch does run, a few
-- times, and at last in every call.
local error, log, M = error, {}, {}
function M.note (m, i) log[#log + 1] = m .. i end
function Count (i) log.n = (log.n or 0) + i end

local function index (i, n)  -- 'local error = error'
  if i > n then error("index " .. i .. " out of range") end
  return i
end
local function logged (i, n)  -- a global table's function
  if i > n then table.insert(log, "log " .. i) end
  return i
end
local function noted (i, n)  -- a module's
  if i > n then M.note("note ", i) end
  return i
end
local function counted (i, n)  -- a global function
  if i > n then Count(i) end
  return i
end
local function long (i, lo, hi)  -- more than 30 instructions, with '..'
  if lo > hi then error("bad range " .. lo .. " to " .. hi) end
  local x, y = i * 2, i * 3
  if x < lo then x = lo elseif x > hi then x = hi end
  if y < lo then y = lo elseif y > hi then y = hi end
  if x > y then x, y = y, x end
  return x + y - i
end

local function run (f, n, lim, hi)
  local s = 0
  for i = 1, n do s = s + f(i, lim, hi) end
  return s
end
local function show (...) print(...); print(#log, log.n, log[1], log[#log]) end

for _, f in ipairs{index, logged, noted, counted, long} do
  local function go (n, lim, hi)  -- a loop of its own for each
    local s = 0
    for i = 1, n do s = s + f(i, lim, hi) end
    return s
  end
  for k = 1, 60 do go(50, f == long and 3 or 50, 90) end
  show(pcall(go, 50, f == long and 3 or 50, 90))
  show(pcall(go, 53, f == long and 91 or 50, 90))
  for k = 1, 20 do pcall(go, 53, f == long and 91 or 50, 90) end
  show(pcall(go, 60, f == long and 91 or 5, 90))
  show(pcall(go, 50, f == long and 3 or 50, 90))
end
-- 'error' is another function by now
error = function (m) log[#log + 1] = m; return m end
show(pcall(run, index, 60, 50))
show(pcall(run, long, 60, 91, 90))
