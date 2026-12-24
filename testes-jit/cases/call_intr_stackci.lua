-- The library intrinsics compute inline only when the real call would
-- neither allocate a CallInfo ('next_ci') nor grow the stack
-- ('checkstackGCp(L, LUA_MINSTACK)' in precallC): otherwise the memory
-- count and the place of a "stack overflow" differ from stock.
-- Run by run.sh; not with the harness: memory counts
local calls = {
  "math.sqrt(4)", "math.floor(2.5)", "math.abs(-3)", "string.byte('abc', 2)",
  "string.sub('abc', 2)", "string.sub('abc', 2, 3)", "string.char(65)",
  "type(1)", "select('#', 1, 2)", "select(2, 1, 2)",
  "math.ceil(2.5)", "math.tointeger(3.0)", "math.type(1)", "math.sin(1)",
  "math.cos(1)", "math.tan(1)", "math.asin(0.5)", "math.acos(0.5)",
  "math.atan(1)", "math.exp(1)", "math.log(2)", "math.min(1, 2)",
  "math.max(1, 2)", "math.random()", "math.random(9)", "math.fmod(7, 3)", "math.ult(1, 2)",
  -- under other names (no builtin in tier 1)
  "FL(2.5)", "SQ(4)", "AB(-3)",
  -- called without a C frame (ljit_r_lib.c)
  "math.min(1, 2, 3)", "table.unpack(T)", "table.concat(T)",
  "string.format('%s:%d %.1e', 'a', 5, 0.5)", "string.format('%s:%d', 'a', 5)",
  "select(3, ipairs(T))",
  -- yields without a longjmp (ljit_r_call.c)
  "coroutine.yield()",
}
T = {"a", "b"}
NAMES = {type(1), math.type(1)}  -- (QLua always has these strings)
FL, SQ, AB = math.floor, math.sqrt, math.abs
collectgarbage("stop")
local function g () return 1 end
-- a fresh coroutine: its first C call allocates a CallInfo (no g());
-- with k locals below the call (after g()), the stack grows
for _, c in ipairs(calls) do
  local f = assert(load("local x = " .. c .. " return x"))
  local b = collectgarbage("count")
  local co = coroutine.create(f)
  coroutine.resume(co)
  local r = {math.tointeger((collectgarbage("count") - b) * 1024)}
  for i = 1, 3 do assert(coroutine.resume(coroutine.create(f))) end
  for k = 0, 36, 3 do
    local locs = {}
    for i = 1, k do locs[#locs + 1] = "local a" .. tostring(i) .. " = " .. tostring(i) end
    local f = assert(load(("local g = ... return function () g() %s local x = %s return x end")
                          :format(table.concat(locs, " "), c)))(g)
    local b = collectgarbage("count")
    local co = coroutine.create(f)
    coroutine.resume(co)
    r[#r + 1] = math.tointeger((collectgarbage("count") - b) * 1024)
    for i = 1, 3 do assert(coroutine.resume(coroutine.create(f))) end
  end
  print(c, table.concat(r, " "))
end
collectgarbage("restart")
-- the overflow is raised by the first C call that cannot grow the stack
local function ovf (first)
  local f = assert(load(([[
    local depth = 0
    local function f ()
      depth = depth + 1
      local x = %s
      local y = math.floor(1.5)
      return f() + y
    end
    return function () local ok, msg = pcall(f) return ok, msg, depth end]]):format(first)))()
  local ok, msg, depth = f()
  print(first, ok, msg, depth)
end
ovf("math.floor(2.5)")
ovf("string.byte('abc', 2)")
ovf("type(1)")
ovf("select('#', 1)")
ovf("math.ceil(2.5)")
ovf("math.min(1, 2.5)")
ovf("math.sin(1)")
ovf("math.type(1)")
ovf("FL(2.5)")
ovf("SQ(4)")
ovf("AB(-3)")
