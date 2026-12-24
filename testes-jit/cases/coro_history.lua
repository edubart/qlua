-- patterns of old bugs of Lua 5.4 and 5.5 around coroutines, to-be-closed
-- variables, errors and the stack (lua.org/bugs.html), in compiled code
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local yield, wrap, create, resume, close = coroutine.yield, coroutine.wrap, coroutine.create, coroutine.resume, coroutine.close
local running, status = coroutine.running, coroutine.status
local function C(f) return setmetatable({}, {__close = f}) end
local function str(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "T" or tostring(t[i]) end
  return #t .. ":" .. table.concat(t, ",")
end
case("vararg results over a yielding __close", function()
  local function test(...) local x <close> = C(yield); return select(1, ...) end
  local function none(...) local x <close> = C(yield); return ... end
  local function loop(...) for i = 1, 3 do local x <close> = C(yield); if i == 2 then return i, ... end end end
  local out = {}
  for _, f in ipairs{test, none, loop} do
    for n = 0, 3 do
      local c = wrap(f); out[#out + 1] = str(c(table.unpack({7, 8, 9}, 1, n)))
      out[#out + 1] = str(pcall(c, "r")); out[#out + 1] = str(pcall(c, "s"))
    end
  end
  return table.concat(out, " ")
end)
case("close itself in __close after an error", function()
  local ok, e = pcall(wrap(function()
    local a <close> = C(function() close(running()) end)
    error("y")
  end))
  local c = create(function() local a <close> = C(function() close() end); local s = 0; for i = 1, 9 do s = s + i end; return s end)
  return ok, e, str(resume(c)), status(c)
end)
case("message handler under a closing variable", function()
  local c = create(function()
    local a <close> = C(function() local x = 134; error(x) end)
    xpcall(yield, function() return "XXX" end)
  end)
  resume(c)
  return close(c)
end)
case("break closes a for with an upvalue", function()
  local closed = 0
  local o1 = C(function() closed = closed + 1 end)
  for i = 1, 5 do for k, v in next, {1}, nil, o1 do local function f() return k end; break end end
  return closed
end)
case("no tail call under a for's closing value", function()
  local log = {}
  local function iter() return function() return true end, 0, 0, C(function() log[#log + 1] = "c" end) end
  local function tail() log[#log + 1] = "t"; return 5 end
  local function foo() for k in iter() do return tail() end end
  return foo(), table.concat(log)
end)
case("status while closing", function()
  local co, log = nil, {}
  co = wrap(function() local x <close> = C(function() log[1] = str(pcall(co)) end); error() end)
  local r = str(pcall(co))
  local c2; c2 = create(function() local x <close> = C(function() log[2] = status(c2); log[3] = str(pcall(close, c2)) end); yield() end)
  resume(c2)
  return r, str(close(c2)), log[1], log[2], log[3]
end)
case("deep nesting of close", function()
  local coro, depth = nil, 0
  for i = 1, 230 do
    local previous = coro
    coro = create(function() local cc <close> = C(function()
      depth = depth + 1; if previous then assert(close(previous)) end end); yield() end)
    resume(coro)
  end
  local ok, e = close(coro)
  return ok, tostring(e):sub(-60), depth
end)
do    -- once each: slow
  local n = 0
  local function func() n = n + 1; pcall(1); wrap(func)() end
  local ok, e = pcall(func); print("resume counts C calls", ok, #e, n)
  local d
  print(xpcall(0, function(...) local f; if d[print(print(t[...]))] then end end))
  local function g(...) return select("#", ...) end
  local function va(k, ...) return g(k, ...) + va(k + 1, k, ...) end
  local lv
  print("varargs", xpcall(va, function(e) local i = 0
    for l = 2, 3 do local k = -1; while true do local nm, v = debug.getlocal(l, k); if not nm then break end; i = i + 1; k = k - 1 end end
    lv = i; return e end, 1), lv)
  local big = {}; for i = 1, 2000 do big[i] = i end
  local function g1(...) return select("#", ...) end
  local function g2() return g1(table.unpack(big)) end
  for i = 1, 100 do collectgarbage("step"); setmetatable({}, {__gc = function() end}); g2() end
  print("finalizers", g2())
  local s = string.rep("a", 2000)
  local function deep(k)
    if k == 0 then print("sub", pcall(string.gsub, s, "X", "X")); print("gc", pcall(collectgarbage)) return end
    local st, msg = pcall(deep, k - 1); if not st then print("error", msg) end
  end
  deep(196)
end
case("extraargs of tail calls", function()
  local function B() return debug.getinfo(1, "t").extraargs end
  local t = setmetatable({}, {__call = function() return B() end})
  return t(), (B())
end)
-- the collector run inside a coroutine that a finalizer closes
do local r
  for i = 1, 70 do
    setmetatable({}, {__gc = function() r = str(pcall(coroutine.isyieldable)) end})
    wrap(collectgarbage)()
  end
  print(r)
end
-- the state closed under running compiled frames
local function v(...) local s = 0; for i = 1, 100 do s = s + i end; return os.exit(s == 5050, true) end
local x <close> = C(function() print("closed", pcall(error, "in close")); error("z") end)
local y <close> = C(function() for i = 1, 3 do local z <close> = C(function() print("inner", i) end) end end)
v()
