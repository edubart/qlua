-- tier 2: the for-loop's internal slots ('(for state)') changed by
-- debug.setlocal between region entries.  OP_FORLOOP tests the type of the
-- step on every iteration (integer step: integer loop over the count in
-- R[A]; otherwise floatforloop, which reads limit and step as floats
-- unchecked); the region reads the step from its slot with the type it
-- had when it compiled, so its entry checks that type.  A self-removing
-- line hook changes the slots after a few iterations; the next back-edge enters the compiled region.  Also: the
-- count and the control variable changed (the region keeps them in
-- registers, loaded with a tag check), and stock's reinterpretation of an
-- integer slot read as a float.  Every result is printed.

local function f(lim)
  local s = 0
  for i = 1, lim do
    s = s + i
    if s > 400 then break end
  end
  return s
end

-- set slot k (of f's frame: 1 lim, 2 s, 3 count, 4 step, 5 i) to v once i >= 10
local function tryf(set)
  for rep = 1, 3 do f(100) end  -- warm up (compiles the region)
  debug.sethook(function(ev, line)
    local info = debug.getinfo(2, "fl")
    if info.func ~= f then return end
    local nm, iv = debug.getlocal(2, 5)   -- (in the loop: i)
    if nm ~= "i" then return end
    if math.type(iv) == "integer" and iv >= 10 then
      for k, v in pairs(set) do debug.setlocal(2, k, v) end
      debug.sethook()
    end
  end, "l")
  local r = f(100)
  debug.sethook()
  print("int", r, math.type(r))
end
-- (states upstream's lua_assert rejects: an integer loop's count or control
-- variable made a float, a float step with an integer count, and the like; a
-- build without assertions gives them a meaning, which the JIT must
-- reproduce.  Which build is this?  A child process tries them in the
-- interpreter)
local PROBE = arg[1] == "probe"
local INVALID = PROBE
if not PROBE then
  local ok, _, code = os.execute("ulimit -c 0; { LUA_JIT=0 " .. arg[-1] .. " " ..
                                 arg[0] .. " probe; } >/dev/null 2>&1")
  assert(ok or code > 128, "the probe failed, but no assertion stopped it")
  INVALID = ok
end
if INVALID then
  tryf{[3] = 5, [4] = -0.0}      -- float step (stock: the float path)
  tryf{[3] = 10, [4] = -0.0}
  tryf{[3] = 5, [4] = 0.0}
  tryf{[4] = 2.5}
  tryf{[3] = 2.0}                -- count made a float (an integer loop still)
  tryf{[5] = 0.5}
end
tryf{[3] = 100.0, [4] = 0.0, [5] = 10.0}   -- a consistent float loop
tryf{[3] = 50.0, [4] = 2.5, [5] = 10.0}
tryf{[4] = 3}                  -- integer step changed, still an integer
tryf{[3] = 2}                  -- count only
tryf{[5] = 50}                 -- control variable

local function g(lim)
  local s = 0.0
  local n = 0
  for i = 1.0, lim, 1.0 do
    s = s + i
    n = n + 1
    if n > 40 then break end
  end
  return s, n
end

-- g's frame: 1 lim, 2 s, 3 n, 4 limit, 5 step, 6 i
local function tryg(set)
  for rep = 1, 3 do g(100.0) end
  debug.sethook(function(ev, line)
    local info = debug.getinfo(2, "fl")
    if info.func ~= g then return end
    local nm, iv = debug.getlocal(2, 6)
    if nm ~= "i" then return end
    if iv >= 10 then
      for k, v in pairs(set) do debug.setlocal(2, k, v) end
      debug.sethook()
    end
  end, "l")
  local r, n = g(100.0)
  debug.sethook()
  print("flt", string.format("%.17g", r), n)
end
if INVALID then
  tryg{[5] = 1}                -- integer step (stock: the integer path)
  tryg{[5] = 2}
  tryg{[5] = 2, [4] = 30}
end

-- the same from a function that the loop calls in every iteration: the region
-- goes on after it, with the count and the step in memory (points
-- t2.entry.itag, t2.for.index).  h's frame: 1 lim, 2 at, 3 set, 4 s, 5 n, 6 count,
-- 7 step, 8 i
local function change(now, set)
  if now then
    for k, v in pairs(set) do debug.setlocal(2, k, v) end
  end
end
local function h(lim, at, set)
  local s, n = 0, 0
  for i = 1, lim do
    s = s + i * 3
    n = n + 1
    if n > 40 then break end
    change(i == at, set)
  end
  return s, n
end
local function tryh(set)
  h(30, 0, set)
  print("call", h(30, 10, set))
end
if INVALID then
  tryh{[7] = 2.5}
  tryh{[7] = 0.5}
  tryh{[8] = 0.5}
  tryh{[8] = 7.0}
end
if PROBE then os.exit(true) end
tryg{[4] = 30, [5] = 1, [6] = 10}   -- a consistent integer loop
tryg{[4] = 5, [5] = 2, [6] = 10}
tryg{[5] = 0.5}
tryg{[4] = 20.0}               -- limit
tryg{[6] = 35.5}               -- control variable
