-- The CALL intrinsics (ljit_s_intr.c: the math builtins and
-- string.byte(s, i)) compute the builtin inline only when the real C call
-- would neither grow the stack nor extend the CallInfo list: precallC
-- needs LUA_MINSTACK free slots ('checkstackp', which raises 'stack
-- overflow' at the builtin's line near the limit) and a CallInfo record
-- ('luaE_extendCI', which allocates).  Here the builtin is the innermost
-- call of a recursion: the error position (message, line, levels,
-- traceback) and the memory the deepest call allocates must match stock.
collectgarbage("incremental")  -- (when the collector runs changes the stack's size)
local withtb = true  -- traceback only once: it walks 333k levels
local function handler (msg)  -- lean: it runs at the overflow point
  local a, b = debug.getinfo(2, "nl"), debug.getinfo(3, "nl")
  local tb = withtb and debug.traceback("tb", 2) or "tb"
  withtb = false
  return msg .. " | " .. tostring(a.name) .. ":" .. a.currentline .. " " ..
         tostring(b.name) .. ":" .. b.currentline .. " | " ..
         tb:match("^[^\n]*\n?[^\n]*\n?[^\n]*\n?[^\n]*")
end

local function floor_rec (n)
  local y = math.floor(n)
  return floor_rec(y + 1) + 1
end
local function sqrt_rec (n)
  local y = math.sqrt(n)
  return sqrt_rec(n + 1) + y
end
local function abs_rec (n)
  local y = math.abs(n)
  return abs_rec(y + 1) + 1
end
local function byte_rec (n)
  local b = string.byte("abc", 1)
  return byte_rec(n + b) + 1
end

local function min_rec (n)
  local y = math.min(n, 2.5)
  return min_rec(n + 1) + y
end
local function sin_rec (n)
  local y = math.sin(n)
  return sin_rec(n + 1) + y
end
local function mtype_rec (n)
  local y = math.type(n)
  return mtype_rec(n + #y) + 1
end
local function fmod_rec (n)
  local y = math.fmod(n, 7)
  return fmod_rec(n + 1) + y
end
local fl = math.floor  -- another name: no builtin in tier 1
local function fl_rec (n)
  local y = fl(n)
  return fl_rec(y + 1) + 1
end

local fs = {fl = fl_rec, floor = floor_rec, sqrt = sqrt_rec, abs = abs_rec, byte = byte_rec,
            min = min_rec, sin = sin_rec, mtype = mtype_rec, fmod = fmod_rec}
for _, name in ipairs{"floor", "sqrt", "abs", "byte", "min", "sin", "mtype",
                      "fmod", "fl"} do
  print(name, xpcall(fs[name], handler, 1))
end
for _, name in ipairs{"floor", "byte", "min", "fl"} do  -- a coroutine has its own stack
  local co = coroutine.wrap(function () return xpcall(fs[name], handler, 2) end)
  print(name, "co", co())
end

-- CallInfo records exist (a thinner recursion extended the list, no GC
-- or error since, so nothing shrank it) but the stack has no room: the
-- builtin's real call raises the overflow
local function thin (n) if n == 0 then return 0 end return thin(n - 1) + 1 end
for _, name in ipairs{"floor", "byte", "sin", "fl"} do
  collectgarbage(); collectgarbage("stop")
  thin(340000)  -- 2 slots a level; floor_rec/byte_rec use 3 (333k levels)
  print(name, "ci", xpcall(fs[name], handler, 3))
  collectgarbage("restart")
end

-- the deepest call is the builtin and reaches a depth never reached
-- before: the real call allocates one more CallInfo (and maybe grows the
-- stack); count the bytes it allocates
local function mkdeep (bi)
  local function deep (n, ...)  -- (without '...' regions make room for two calls)
    if n == 0 then return bi(n) end
    return deep(n - 1) + 1
  end
  return deep
end
local function bytes (f, n)
  collectgarbage(); collectgarbage("stop")
  local before = collectgarbage("count") * 1024
  f(n)
  local d = collectgarbage("count") * 1024 - before
  collectgarbage("restart")
  return d
end
local bis = {  -- (not tail calls: CALL, not TAILCALL)
  floor = function (n) local r = math.floor(n); return r end,
  sqrt = function (n) local r = math.sqrt(n); return r end,
  abs = function (n) local r = math.abs(n); return r end,
  byte = function (n) local r = string.byte("x", n + 1); return r end,
  min = function (n) local r = math.min(n, 3); return r end,
  cos = function (n) local r = math.cos(n); return r end,
  mtype = function (n) local r = math.type(n); return r end,
  ult = function (n) local r = math.ult(n, 3); return r end,
  fl = function (n) local r = fl(n); return r end,
}
for _, name in ipairs{"floor", "sqrt", "abs", "byte", "min", "cos", "mtype",
                      "ult", "fl"} do
  local co = coroutine.create(function ()
    local deep = mkdeep(bis[name])
    local out = {}
    for i = 1, 70 do deep(5) end  -- compile at any threshold
    for _, n in ipairs{10, 20, 40, 41, 80, 200, 201, 1000} do
      out[#out + 1] = string.format("%d:%d", n, bytes(deep, n))
    end
    return table.concat(out, " ")
  end)
  print(name, "alloc", coroutine.resume(co))
end
