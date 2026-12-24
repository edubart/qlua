-- recursion through metamethods ends with "C stack overflow" near depth 200
-- (each counts as a C call), recursion through '__call' and plain calls with
-- "stack overflow"; the exact depth, also from other depths and coroutines
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make
local function first (ok, e) return ok, (tostring(e):gsub("\n.*", "")) end

local expr = {__index = "a.x", __add = "a + b", __mul = "a * 2", __unm = "-a", __len = "#a",
  __concat = "a .. b", __eq = "a == b", __lt = "a < b", __le = "a <= b"}
for _, form in ipairs(forms) do
  local mt, d, limit = {}, 0, 0
  if form.ev ~= "__call" then
    -- the same operation again inside, by a function of its own for each form
    local again
    mt[form.ev] = function (a, b)
      d = d + 1
      if d == limit then return type end
      local r = again(1)
      return form.name == "selfkey" and type or r
    end
    local o = setmetatable({}, mt)
    again = make(form, o, setmetatable({}, mt))
    hot(form.name .. " under", function () d, limit = 0, 50; again(1); return d end, 20)
    hot(form.name .. " over", function () d, limit = 0, 0
      local ok, e = first(pcall(again, 1)); return ok, e, d end, 5)
  end
end

-- directly, without a function between
for _, ev in ipairs{"__index", "__add", "__mul", "__unm", "__len", "__concat", "__eq",
                    "__lt", "__le"} do
  local mt = {}
  local count = {0}
  mt[ev] = assert(load("local count = ...\nreturn function (a, b)\n" ..
    "count[1] = count[1] + 1\nlocal r = " .. expr[ev] .. "\nreturn r\nend", "=" .. ev))(count)
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  local start = load("local a, b = ...\nlocal r = " .. expr[ev] .. "\nreturn r", "=start")
  hot(ev .. " main", function () count[1] = 0
    local ok, e = first(pcall(start, a, b)); return ok, e, count[1] end, 10)
  hot(ev .. " coroutine", function () count[1] = 0
    local ok, e = first(coroutine.resume(coroutine.create(start), a, b))
    return ok, e, count[1] end, 10)
  -- pcall counts too; a plain Lua call does not
  local function plain (n) if n == 0 then return (start(a, b)) end return (plain(n - 1)) end
  local function under (n) if n == 0 then return start(a, b) end
    local ok, e = pcall(under, n - 1); error(e, 0) end
  hot(ev .. " plain 30", function () count[1] = 0
    local ok, e = first(pcall(plain, 30)); return ok, e, count[1] end, 10)
  hot(ev .. " pcall 30", function () count[1] = 0
    local ok, e = first(pcall(under, 30)); return ok, e, count[1] end, 10)
end

-- the traceback at the limit
local tb = setmetatable({}, {__add = function (a, b) return (a + b) end})
hot("traceback", function () return select(2, xpcall(function () return (tb + 1) end, debug.traceback)) end, 5)

-- the count is given back: after errors, yields, returns
local n = 0
local R = setmetatable({}, {__add = function (a, b)
  n = n + 1
  if b == 0 then return 0 end
  return a + (b - 1)
end, __sub = function (a, b) if b == 0 then return coroutine.yield() end return a - (b - 1) end})
hot("balance error", function ()
  for i = 1, 30 do pcall(function () return R + 0.5 end); pcall(function () return R + {} end) end
  n = 0
  local ok, e = first(pcall(function () return R + 1000 end))
  return ok, e, n
end, 5)
hot("balance yield", function ()
  local cos = {}
  for i = 1, 5 do cos[i] = coroutine.wrap(function () return R - 100 end); cos[i]() end
  for i = 1, 5 do cos[i](1) end
  n = 0
  local ok, e = first(pcall(function () return R + 1000 end))
  return ok, e, n
end, 5)
-- after a resume the count starts again
hot("resumed", function ()
  local co = coroutine.create(function ()
    coroutine.yield()
    n = 0
    local ok, e = first(pcall(function () return R + 1000 end))
    return ok, e, n
  end)
  coroutine.resume(co)
  return coroutine.resume(co)
end, 5)
-- a resume starts the count at its own level, though metamethods that were
-- interrupted are still active; as these return, nothing is taken from it
local Z
Z = setmetatable({}, {__add = function (a, b)
  if b > 0 then local r = a + (b - 1); return r end
  local got = coroutine.yield("bottom")
  n = 0
  local ok, e = first(pcall(function () return R + 1000 end))
  return M.str(ok, e, n, coroutine.isyieldable())
end})
hot("unwound after a resume", function ()
  local co = coroutine.create(function (d)
    local r = Z + d
    n = 0
    local ok, e = first(pcall(function () return R + 1000 end))
    local s = M.str(ok, e, n, coroutine.isyieldable())
    local again = coroutine.yield("top")
    return r, s, (pcall(function () return Z + d end))
  end)
  local _, a = coroutine.resume(co, 150)
  local _, b = coroutine.resume(co)
  local _, c = coroutine.resume(co)
  return a, b, c, coroutine.resume(co)
end, 5)
-- an error after the resume, caught below and above the interrupted ones
hot("error after a resume", function ()
  local X
  X = setmetatable({}, {__add = function (a, b)
    if b > 0 then return (a + (b - 1)) end
    coroutine.yield()
    error("late", 0)
  end})
  local co = coroutine.create(function ()
    local ok, e = pcall(function () return X + 120 end)
    n = 0
    local _, e2 = first(pcall(function () return R + 1000 end))
    return ok, e, e2, n
  end)
  coroutine.resume(co)
  return coroutine.resume(co)
end, 5)
-- the message handler has some levels more, then "error in error handling"
hot("handler", function ()
  local m = 0
  local ok, e = xpcall(function () return R + 1000 end, function (e)
    n = 0
    m = m + 1
    local r = R + 5
    return e .. " handled " .. n .. " " .. m
  end)
  return ok, e, m
end, 5)
hot("handler, too deep", function ()
  local m = 0
  local ok, e = xpcall(function () return R + 1000 end, function (e)
    n = 0
    m = m + 1
    local r = R + 1000
    return "not here"
  end)
  return ok, e, m, n
end, 5)

-- metamethods in a coroutine that a metamethod resumes
local W
W = setmetatable({}, {__add = function (a, b)
  n = n + 1
  return coroutine.wrap(function () return a + (b + 1) end)()
end})
hot("nested coroutines", function () n = 0
  local ok, e = first(pcall(function () return W + 1 end))
  return ok, (e:gsub("^.*: ", "")), n end, 5)

-- '__call' is an ordinary call: only Lua's stack limits it
local K = setmetatable({}, {__call = function (self, n) if n == 0 then return 0 end
  return 1 + self(n - 1) end})
hot("call deep", function () return K(5000) end, 5)
hot("call overflow", function ()
  local ok, e = first(pcall(K, 1e7)); return ok, e end, 2)
local T = setmetatable({}, {__call = function (self, n) if n == 0 then return "end" end
  return self(n - 1) end})
hot("call tail", function () return T(300000) end, 2)

-- Lua's stack ends inside a metamethod
local S = setmetatable({}, {__add = function (a, b) return b end,
                            __index = function (t, k) local a, b, c = k, k, k; return a end})
local function down (i) local x = S + i; local y = S.z; return 1 + down(i + 1) end
hot("stack overflow around", function ()
  local ok, e = first(pcall(down, 1)); return ok, (e:gsub(":%d+:", ":N:")) end, 3)
