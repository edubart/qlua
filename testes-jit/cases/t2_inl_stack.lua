-- tier 2 (t2inl): an inlined callee runs in place of the call only when
-- the real call would neither grow the stack ('checkstackGCp(L, fsize)'
-- in luaD_precall) nor allocate a CallInfo ('next_ci'): the region checks
-- both at its entry (t2_roomi).  Ports of t2_bi_stack.lua with an inlined
-- callee whose frame is large (20 registers) as the innermost call: a
-- loop whose first iterations make no call, so that the region (entered
-- at the first back-edge) makes the first one.
-- Run by stockdiff.sh (and diff.sh); not with the harness: memory counts
local BIG = [[
  local function big (x)
    local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
    local b1, b2, b3, b4, b5, b6, b7, b8, b9, b10 = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
    return x * 2 + 1
  end
]]

-- 1. a fresh coroutine: the loop's first call allocates the coroutine's
-- first CallInfo above the function's
collectgarbage("stop")
do
  local f = assert(load(BIG .. [[
    return function (n)
      local r = 0
      for i = 1, n do
        if i > 3 then local x = big(i); r = r + x else local x, y = 0, 0; r = r + x end
      end
      return r
    end]]))()
  local out = {}
  for k = 1, 70 do  -- (compiled after a few runs, at any threshold)
    local b = collectgarbage("count")
    local co = coroutine.create(f)
    local ok, r = coroutine.resume(co, 6)
    out[#out + 1] = math.tointeger((collectgarbage("count") - b) * 1024)
                    .. ":" .. tostring(r)
  end
  print("ci", out[1], out[2], out[#out])
end
collectgarbage("restart")

-- 2. the stack overflow is raised by the first call that cannot grow the
-- stack: the loop's call of big (20 slots; the recursion needs fewer) at
-- the same depth, line and traceback as stock
local function handler (msg)
  local a, b = debug.getinfo(2, "nl"), debug.getinfo(3, "nl")
  return msg .. " | " .. tostring(a.name) .. ":" .. a.currentline .. " " ..
         tostring(b.name) .. ":" .. b.currentline
end
local REC = BIG .. [[
  local depth = ...
  local function rec (n)
    depth.n = depth.n + 1
    local x = 0
    for i = 1, 3 do
      if i > 1 then local y = big(i); x = x + y else local y, z = 0, 0; x = x + y end
    end
    return rec(n + 1) + x
  end
  return rec]]
for _, co in ipairs{false, true} do
  local d = {n = 0}
  local rec = assert(load(REC))(d)
  local ok, msg
  collectgarbage(); collectgarbage("stop")  -- (the stack shrinks in a GC)
  if co then
    ok, msg = coroutine.wrap(function () return xpcall(rec, handler, 1) end)()
  else
    ok, msg = xpcall(rec, handler, 1)
  end
  collectgarbage("restart")
  print("ovf", co, ok, msg, d.n)
end

-- 3. CallInfo records exist (a thinner recursion extended the list, no GC
-- since) but the stack has no room: big's real call raises
local function thin (n) if n == 0 then return 0 end return thin(n - 1) + 1 end
do
  local d = {n = 0}
  local rec = assert(load(REC))(d)
  collectgarbage(); collectgarbage("stop")
  thin(400000)
  print("ovfci", xpcall(rec, handler, 1))
  print("depth", d.n)
  collectgarbage("restart")
end
