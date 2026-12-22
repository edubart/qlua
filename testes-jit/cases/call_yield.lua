-- coroutine.yield without a 'longjmp' ('coyield', ljit_r_call.c): yields
-- that may take it, and yields below a C function, which may not.
-- Mutation points t1.yield.*; CallInfo and stack room:
-- call_intr_stackci.lua; hooks and threads without 'lua_resume':
-- asynchook.lua.
local yield, wrap, create, resume = coroutine.yield, coroutine.wrap, coroutine.create, coroutine.resume
local status, close = coroutine.status, coroutine.close
local function deep (n) if n > 0 then deep(n - 1) end return n end  -- makes CallInfos
local function str (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = type(t[i]) == "table" and "T" or tostring(t[i]) end
  return table.concat(t, ",")
end
-- run 'f' as a coroutine to its end, resuming with 1, 2, ...; print all
local function drive (name, f, ...)
  local first, last
  for round = 1, 30 do
    local out = {}
    local co = create(function (...) deep(8) return f(...) end)
    local r = str(resume(co, ...))
    for i = 1, 60 do
      out[#out + 1] = r
      if status(co) == "dead" then break end
      r = str(resume(co, i, i * 0.5, nil))
    end
    out[#out + 1] = status(co) .. str(close(co))
    last = table.concat(out, " | ")
    first = first or last
  end
  print(name, first, last == first or last)
end

-- numbers of arguments and results
drive("args", function (...)
  yield() yield(1) yield(1, nil) yield(...)
  local a = yield(2)
  local b, c, d, e = yield(a)
  yield(b, c, d, e)
  local t = {yield(yield(yield("x")), "y")}
  return #t, select("#", yield(table.unpack(t))), (yield())
end, 7, nil, nil)
drive("tail", function (a) return yield(a, "tail") end, 5)
drive("loop", function (n) local s = 0 for i = 1, n do s = s + yield(i, s) end return s end, 20)
drive("many", function () return select("#", yield(table.unpack({}, 1, 200))) end)
drive("nested call", function ()
  local function g (i) if i == 0 then return yield("bottom") end return g(i - 1) + 1 end
  return g(5), g(3)
end)
drive("vararg", function (...) local function v (...) local x = ... yield(...) return x, ... end return v(...) end, 1, 2, 3)
drive("other name", function () local t = {y = yield} local s = "" for i = 1, 5 do s = s .. t.y(i) end return s end)
drive("self name", function () local t = {y = yield} return (t:y() or 0) + t:y(1) end)

-- below C functions
drive("pcall", function ()
  local a, b = pcall(function () local x = yield("in") if x == 1 then error("E" .. x, 0) end return x end)
  local c, d = pcall(function () return yield("in2") end)
  local e, f = pcall(yield, "direct")
  local g = yield("after")
  return a, b, c, d, e, f, g
end)
drive("pcall error after", function ()
  local r = {}
  for i = 1, 4 do
    local a, b = pcall(function () yield(i) yield(-i) if i % 2 == 0 then error({}) end return "ok" .. i end)
    r[i] = tostring(a) .. type(b)
    yield(r[i])
  end
  return table.concat(r)
end)
drive("xpcall", function ()
  return xpcall(function () yield(1) error("x", 0) end, function (m) return "H" .. m .. tostring(coroutine.isyieldable()) end)
end)
drive("dofile-like", function () return select(2, load("local y = ... y('L1') return y('L2')")(yield)) end)
local M = {}
for _, e in ipairs{"add", "concat", "index", "eq", "lt", "le", "len", "unm", "call", "newindex", "band", "idiv"} do
  M["__" .. e] = function (a, b) local r = yield(e) local s = yield(e, r) return s end
end
drive("metamethods", function ()
  local a, b = setmetatable({}, M), setmetatable({}, M)
  local s = str(a + 1, a .. "x", a.foo, a == b, a < b, a <= b, #a, -a, a(1), a & 1, a // 1)
  a.z = 1
  return s, yield("end")
end)
drive("iterator", function ()
  local s = 0
  for i, j in function (_, c) local r = yield(c) if r < 12 then return r, c end end, nil, 0 do s = s + i + (j or 0) yield("body", s) end
  for r in yield, "st", 0 do s = s + 1 if s > 60 then break end end  -- yield is the iterator
  return s
end)
drive("wrap iterator", function ()
  local s = 0
  for a, b in wrap(function () for i = 1, 10 do yield(i, yield(i)) end end) do s = s + a + (b or 0) end
  return s
end)
drive("close", function ()
  local log = {}
  do
    local x <close> = setmetatable({}, {__close = function (_, e) log[#log + 1] = yield("c1", e) end})
    local y <close> = setmetatable({}, {__close = function (_, e) log[#log + 1] = yield("c2", e) yield("c3") end})
    yield("body")
  end
  local ok, e = pcall(function ()
    local z <close> = setmetatable({}, {__close = function (_, e) yield("c4", e) error("in close", 0) end})
    yield("b2") error("first", 0)
  end)
  local function ret () local w <close> = setmetatable({}, {__close = function () yield("c5") end}) return yield("r"), 2 end
  return table.concat(log, "-"), ok, e, ret()
end)

-- not yieldable: below functions that cannot be yielded across
drive("sort", function () return pcall(table.sort, {3, 1, 2}, function (a, b) yield("no") return a < b end) end)
drive("gsub", function () return pcall(string.gsub, "abc", ".", function (c) return yield(c) end) end)
drive("sort then", function ()
  yield(1) pcall(table.sort, {3, 1, 2}, function (a, b) yield() end) yield(2)
  return coroutine.isyieldable()
end)
print("main", coroutine.isyieldable(), pcall(yield, 1))
for i = 1, 30 do local ok, e = pcall(function () return yield(i) end) if i % 29 == 1 then print("main", ok, e) end end

-- coroutine.close from the depth of 'resume': its __close methods run at
-- the C depth of the coroutine but are not yieldable
do
  local r = {}
  for i = 1, 30 do
    local co = create(function ()
      deep(8)
      local x <close> = setmetatable({}, {__close = function (_, e) deep(3) local v = yield("no", e) r[#r + 1] = "resumed" end})
      yield(1)
    end)
    resume(co)
    r[#r + 1] = str(close(co)) .. status(co)
    r[#r + 1] = str(resume(co))
  end
  print("close yields", r[1], r[2], r[#r - 1], r[#r], #r)
  local co = create(function () deep(8) yield(1) yield(2) end)
  resume(co) print(close(co), status(co), resume(co))
  co = create(function () local x <close> = setmetatable({}, {__close = function () error("ec", 0) end}) deep(8) yield(1) end)
  resume(co) print(close(co)) print(status(co))
  -- closes itself
  co = create(function () deep(8) yield(1) coroutine.close(coroutine.running()) yield(2) end)
  print(resume(co)) print(resume(co)) print(status(co))
end

-- nested coroutines, each at its own C depth
do
  local function nest (d)
    return wrap(function ()
      deep(8)
      if d == 0 then for i = 1, 3 do yield("leaf" .. i) end return end
      for x in nest(d - 1) do yield(d .. x) end
      yield("end" .. d)
    end)
  end
  for i = 1, 20 do
    local t = {}
    for x in nest(6) do t[#t + 1] = x end
    if i % 19 == 1 then print("nest", table.concat(t, " ")) end
  end
  -- the same coroutine resumed from several depths
  local co = wrap(function () deep(8) local s = 0 while true do s = s + yield(s) end end)
  co()
  local function from (d, v) if d == 0 then return co(v) end return select(2, pcall(from, d - 1, v)) end
  local t = {}
  for i = 1, 60 do t[#t + 1] = from(i % 7, i) end
  print("depths", table.concat(t, " "))
end

-- errors through wrap
for i = 1, 30 do
  local w = wrap(function () deep(8) yield(1) error("werr") end)
  w()
  local ok, e = pcall(w)
  local ok2, e2 = pcall(w)
  if i % 29 == 1 then print("wrap", ok, e, ok2, e2) end
end

-- at the C-call limit
do
  local function rec (d)
    local co = create(function () deep(3) local ok, n = rec(d + 1) yield(ok, n) return "x" end)
    local ok, a, b = resume(co)
    if not ok then return a, d end
    assert(resume(co))
    return a, b
  end
  for i = 1, 3 do print("limit", rec(1)) end
end

-- a suspended coroutine, as debug sees it
do
  local co = create(function (a, ...) local b = a * 2 deep(8) for i = 1, 100 do local c = yield(b, i) end end)
  for i = 1, 50 do resume(co, 21, "va") end
  print((debug.traceback(co):gsub("\n%s*", " / ")))
  print((debug.traceback(co, "msg", 1):gsub("\n%s*", " / ")))
  local i0, i1 = debug.getinfo(co, 0, "nSltu"), debug.getinfo(co, 1, "nSltu")
  print(i0.what, i0.name, i0.namewhat, i0.currentline, i0.istailcall, i1.what, i1.currentline, i1.nups)
  for l = 0, 1 do for i = 1, 10 do local n, v = debug.getlocal(co, l, i) if not n then break end
    if n:sub(1, 1) ~= "(" or l == 0 then io.write(l, ":", n, "=", tostring(v), " ") end end end print()
  print(status(co), select("#", resume(co)), debug.setlocal(co, 1, 2, "new"), resume(co))
  co = create(function () return yield("t") end)
  resume(co)
  print((debug.traceback(co):gsub("\n%s*", " / ")))
end

-- hooks: set before, inside, from the body and per coroutine
do
  local log = {}
  local function hook (e, l) local i = debug.getinfo(2, "nS") log[#log + 1] = e:sub(1, 1) .. (i.what == "C" and "C" or "") .. (l or "") end
  local function body (n)
    for i = 1, n do
      yield(i)
      if i == 2 then debug.sethook(hook, "crl") end
      if i == 4 then debug.sethook() end
    end
    return "done"
  end
  for r = 1, 20 do
    log = {}
    local co = create(body)
    for i = 1, 8 do log[#log + 1] = str(resume(co, 6)) end
    log[#log + 1] = "/"
    co = create(body)
    debug.sethook(co, hook, "cr")
    for i = 1, 8 do log[#log + 1] = str(resume(co, 1)) end
    if r % 19 == 1 then print("hooks", table.concat(log, " ")) end
  end
  debug.sethook()
end

-- collections while many are suspended, and the stack moved between
do
  local cs = {}
  for i = 1, 50 do cs[i] = wrap(function () deep(i) local t = {i} for k = 1, 20 do t[#t + 1] = yield(k * i, {}) deep(k * 5) end return #t end) end
  local h = 0
  for k = 1, 21 do for i = 1, 50 do h = (h * 31 + cs[i](k)) % 1000003 end if k % 5 == 0 then collectgarbage() end end
  print("gc", h)
end
