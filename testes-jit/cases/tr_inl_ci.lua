-- regions: a builtin called by an inlined callee.  In stock the C function
-- gets the CallInfo after the callee's, which a new coroutine must allocate;
-- the region checks only the first free one ('t2_room', the MATH_GUARD of
-- the register-preserving stencils) as if the callee had no frame.
-- Run by run.sh; not with the harness: memory counts
collectgarbage("stop")
local sqrt, max = math.sqrt, math.max
local function leaf(x, y)                -- a builtin in registers
  local a = 0.5
  if y > 0 then a = sqrt(x) end
  return a + x
end
local function leaf2(x, y)               -- one in memory
  local a = 0.5
  if y > 0 then a = max(x, 2.0) end
  return a + x
end
local function make(g, before)           -- 'before': a builtin of the caller
  return load([[local g, sqrt = ... return function(n, at)
    local s, t = 0.0, 1.0
    for i = 1, n do
      s = s + i * 0.5; t = t + s; s = s - t * 0.25; t = t * 0.5 + 1.0
      s = s * 0.5; t = t + 2.0
]] .. before .. [[
      if i > 3 then s = s + g(s, i - at) end   -- (not in the first ones)
    end
    return s
  end]])(g, sqrt)
end
local function run(print)
  for k, g in ipairs{leaf, leaf2, leaf, leaf2} do
    local f = make(g, k > 2 and "t = t + sqrt(s * s)" or "")
    for r = 1, 100 do
      local at = r % 2 == 0 and 8 or 20      -- 20: the builtin does not run
      local co = coroutine.create(f)
      local b = collectgarbage("count")
      local ok, v = coroutine.resume(co, 12, at)
      print(k, r, ok, v, (collectgarbage("count") - b) * 1024)
    end
  end
end
run(type)    -- (what the JIT itself allocates once)
run(print)
