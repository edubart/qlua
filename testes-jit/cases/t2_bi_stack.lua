-- tier 2 (t2bi): a builtin in a loop region computes inline only when the
-- real call would neither allocate a CallInfo ('next_ci') nor grow the
-- stack ('checkstackGCp(L, LUA_MINSTACK)' in precallC): the region checks
-- both at its entry (t2_room).  Ports of call_intr_stackci.lua and
-- call_intr_stackovf.lua to loops whose first iterations make no call, so
-- that the region (entered at the first back-edge) makes the first one.
-- Run by stockdiff.sh (and diff.sh); not with the harness: memory counts

-- 1. a fresh coroutine: the loop's first builtin call allocates the
-- coroutine's first CallInfo above the function's
collectgarbage("stop")
-- (both branches leave the same types in the call's slots: the region's
-- dataflow does not merge a typed slot with an untyped one)
local srcs = {
  floor = "local x = floor(i + 0.5); r = r + x else local x, y = 0, 0.5; r = r + x",
  sqrt = "local x = sqrt(i * 0.5); r = r + x else local x, y = 0.0, 0.5; r = r + x",
  abs = "local x = abs(-i); r = r + x else local x, y = 0, 0; r = r + x",
  floori = "local x = floor(i); r = r + x else local x, y = 0, 0; r = r + x",
}
local names = {}
for k in pairs(srcs) do names[#names + 1] = k end
table.sort(names)
for _, name in ipairs(names) do
  local f = assert(load(([[
    local floor, sqrt, abs = math.floor, math.sqrt, math.abs
    return function (n)
      local r = 0.0
      for i = 1, n do
        if i > 3 then %s end
      end
      return r
    end]]):format(srcs[name])))()
  local out = {}
  for k = 1, 70 do  -- (compiled after a few runs, at any threshold)
    local b = collectgarbage("count")
    local co = coroutine.create(f)
    local ok, r = coroutine.resume(co, 6)
    out[#out + 1] = math.tointeger((collectgarbage("count") - b) * 1024)
                    .. ":" .. tostring(r)
  end
  print("ci", name, out[1], out[2], out[#out])
end
collectgarbage("restart")

-- 2. the stack overflow is raised by the first call that cannot grow the
-- stack: the loop's builtin (it needs LUA_MINSTACK slots, the recursion
-- fewer) at the same depth, line and traceback as stock
local function handler (msg)
  local a, b = debug.getinfo(2, "nl"), debug.getinfo(3, "nl")
  return msg .. " | " .. tostring(a.name) .. ":" .. a.currentline .. " " ..
         tostring(b.name) .. ":" .. b.currentline
end
local depth = 0
local fsrc = {
  floor = "local y = floor(i + 0.5); x = x + y else local y, z = 0, 0.5; x = x + y",
  sqrt = "local y = sqrt(i * 0.5); x = x + y else local y, z = 0.0, 0.5; x = x + y",
  abs = "local y = abs(-i); x = x + y else local y, z = 0, 0; x = x + y",
}
for _, name in ipairs{"abs", "floor", "sqrt"} do
  local rec
  for _, co in ipairs{false, true} do
    depth = {n = 0}
    local d = depth
    rec = assert(load(([[
      local floor, sqrt, abs = math.floor, math.sqrt, math.abs
      local depth = ...
      local function rec (n)
        depth.n = depth.n + 1
        local x = 0.0
        for i = 1, 3 do
          if i > 1 then %s end
        end
        return rec(n + 1) + x
      end
      return rec]]):format(fsrc[name])))(d)
    local ok, msg
    collectgarbage(); collectgarbage("stop")  -- (the stack shrinks in a GC)
    if co then
      ok, msg = coroutine.wrap(function () return xpcall(rec, handler, 1) end)()
    else
      ok, msg = xpcall(rec, handler, 1)
    end
    collectgarbage("restart")
    print("ovf", name, co, ok, msg, d.n)
  end
end

-- 3. CallInfo records exist (a thinner recursion extended the list, no GC
-- since) but the stack has no room: the builtin's real call raises
local function thin (n) if n == 0 then return 0 end return thin(n - 1) + 1 end
for _, name in ipairs{"abs", "floor", "sqrt"} do
  local d = {n = 0}
  local rec = assert(load(([[
    local floor, sqrt, abs = math.floor, math.sqrt, math.abs
    local depth = ...
    local function rec (n)
      depth.n = depth.n + 1
      local x = 0.0
      for i = 1, 3 do
        if i > 1 then %s end
      end
      return rec(n + 1) + x
    end
    return rec]]):format(fsrc[name])))(d)
  collectgarbage(); collectgarbage("stop")
  thin(400000)
  print("ovfci", name, xpcall(rec, handler, 1))
  print("depth", d.n)
  collectgarbage("restart")
end
