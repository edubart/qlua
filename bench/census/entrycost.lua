-- Cost of one tier-2 region entry + exit: an inner numeric loop of n
-- iterations (a tier-2 region) inside an outer loop (not a region, as it
-- contains a loop).  Run with and without LUA_JIT_OFF=t2 and compare.
-- usage: lua entrycost.lua [total inner iterations, default 2^25] [n]
local total = tonumber(arg and arg[1]) or (1 << 25)
local function run (n, outer)
  local s = 0
  for i = 1, outer do
    for j = 1, n do s = s + j * i end
  end
  return s
end
local ns = {1, 2, 4, 8, 16, 64}
if arg and arg[2] then ns = {tonumber(arg[2])} end
for _, n in ipairs(ns) do
  local outer = total // n
  run(n, 1000)  -- warm up: compile
  local best = math.huge
  for _ = 1, 3 do
    local t0 = os.clock()
    run(n, outer)
    local t = os.clock() - t0
    if t < best then best = t end
  end
  io.write(string.format("n=%-3d outer=%-9d %.4f s  %.2f ns/outer  %.2f ns/inner\n",
    n, outer, best, best / outer * 1e9, best / total * 1e9))
end
