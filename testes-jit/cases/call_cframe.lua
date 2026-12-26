-- C functions called by compiled code without 'luaD_precall' (cframe and
-- luaJ_h_callslow, ljit_r_call.c; points t1.cframe.*, t1.ccall.*).  CallInfo and
-- stack: call_intr_stackci.lua; hooks set by signals: asynchook.lua
-- needs names: without them stock itself prints different garbage
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function where (e) return (tostring(e):gsub("0x%x+", "PTR"):gsub("\n%s*", "|")) end

-- none, one and more results, wanted none to three
-- all slots of the function that indexes the result ('__index' is called above
-- its frame): what the calls leave in those above its variables
local function slots (o)
  return setmetatable({}, {__index = function (_, tag)
    for i = 1, 60 do
      local n, v = debug.getlocal(2, i)
      if n == nil then break end
      o[#o + 1] = (type(v) == "function" or type(v) == "table") and type(v) or tostring(v)
    end
    o[#o + 1] = tag
  end})
end
local rawset, rawequal, find, tostring, wrap = rawset, rawequal, string.find, tostring, coroutine.wrap
local collect, unpack = collectgarbage, table.unpack
case("results", function ()
  local t, o = {}, {}
  local S = slots(o)
  local function f (s, x)
    if x then  -- (more slots than regions allow: they may leave out what is dead)
      x(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    end
    math.randomseed(1); x = S.none; rawequal(s, s); x = S.one
    find(s, "b"); x = S.x
    local a = find(s, "b"); x = S.x
    local b, c = find(s, "b"); x = S.x
    local d, e, g = find(s, "(b)"); x = S.x
    local h = unpack({}); local i, j = unpack({}); x = S.x
    return a, b, c, d, e, g, h, i, j, select("#", find(s, "(b)")), (find(s, "(b)"))
  end
  collectgarbage()  -- (clears dead slots: else they depend on when the collector last ran)
  local r = table.pack(f("abc", nil))
  for i = 1, r.n do o[#o + 1] = tostring(r[i]) end
  return table.concat(o, " ")
end)

-- C closures; functions that call back, grow the stack, yield, raise
case("back", function (it)
  local o = {}
  for w in string.gmatch("a bb ccc", "%a+") do o[#o + 1] = w end
  local g = string.gmatch("x=1, y=2", "(%w+)=(%w+)")
  local k, v = g(); o[#o + 1] = k .. v; k = g(); o[#o + 1] = k; o[#o + 1] = tostring((g())); g()
  local function deep (n) if n == 0 then return "d" end return (deep(n - 1)) end
  local s = string.gsub("abc", "%a", function (c) return deep(it * 5) .. c end)
  o[#o + 1] = s
  local t = {3, 1, 2}; table.sort(t, function (a, b) deep(20); return a > b end); o[#o + 1] = table.concat(t)
  local co = wrap(function (a)
    local x = coroutine.yield(a); local ok, y = pcall(function () return coroutine.yield(x) .. "p" end)
    local z = select(2, pcall(coroutine.yield, y)); return z
  end)
  for i = 1, 4 do o[#o + 1] = tostring(co(i)) end
  o[#o + 1] = where(select(2, pcall(co)))
  local function bad (s) local x = find(s, "[a"); return x end
  o[#o + 1] = where(select(2, xpcall(bad, debug.traceback, "a")))
  o[#o + 1] = where(select(2, xpcall(function (s) local y = string.gsub(s, "a", bad); return y end, debug.traceback, "a")))
  o[#o + 1] = where(select(2, xpcall(function () local x = tostring(); return x end, debug.traceback)))
  return table.concat(o, " ")
end)

-- a hook that the function sets sees its return (point t1.ccall.hook)
case("sethook", function ()
  local o, sethook = {}, debug.sethook
  local function h (ev) o[#o + 1] = ev .. ":" .. tostring(debug.getinfo(2, "S").what) end
  local function f (mask) sethook(h, mask); local a = rawequal(1, 2); sethook(); return a end
  local function g (mask) local x = sethook(h, mask); local a = rawequal(1, 2); x = sethook(); return a end
  f("r"); g("r"); f("cr"); g("cr"); f("c")
  return table.concat(o, " ")
end)

-- memory errors and collections inside
case("gc", function (it)
  local n = 0
  local mt = {__gc = function () n = n + 1 end}
  for i = 1, 20 do local x = setmetatable({}, mt); collect("step", 10); local y = tostring(i) end
  x = nil; collect(); collect()
  return n
end)
