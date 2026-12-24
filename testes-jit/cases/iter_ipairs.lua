-- generic 'for' over the iterator of 'ipairs' (computed inline by
-- TFORCALL when its guards hold, ljit_s_loop.c): every value is printed
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger

local function dump (t, n)
  local o = {}
  for i = 1, n do o[i] = tostring(t[i]) end
  return table.concat(o, ",")
end

-- holes, false values, the hash part, one and three loop variables
case("holes", function ()
  local o = {}
  for i, v in ipairs({1, 2, nil, 4}) do o[#o + 1] = i .. "=" .. v end
  for i, v in ipairs({false, false, 3, nil, 5}) do o[#o + 1] = i .. "=" .. tostring(v) end
  local h = {}
  for i = 9, 1, -1 do h[i] = i * i end  -- keys in the hash part
  for i, v in ipairs(h) do o[#o + 1] = i .. ":" .. v end
  for i, v in ipairs({1, 2, [3] = 3, [4] = 4}) do o[#o + 1] = i .. "+" .. v end
  for i in ipairs({"a", "b"}) do o[#o + 1] = i end
  for i, v, x in ipairs({"a", "b"}) do o[#o + 1] = i .. v .. tostring(x) end
  for i, v in ipairs({}) do o[#o + 1] = "never" end
  return table.concat(o, " ")
end)

-- an __index that answers for absent keys (function and table), on
-- every iteration or only after some
case("index", function (it)
  local o = {}
  local t = setmetatable({1, 2, 3}, {__index = function (t, k)
    if k <= 6 then return k * 10 end end})
  for i, v in ipairs(t) do o[#o + 1] = i .. "=" .. v end
  local u = setmetatable({1, nil, 3}, {__index = {[2] = "two", [4] = "four"}})
  for i, v in ipairs(u) do o[#o + 1] = i .. "=" .. v end
  -- a metatable without __index: absent keys end the loop
  local w = setmetatable({1, 2}, {__newindex = rawset})
  for i, v in ipairs(w) do o[#o + 1] = i .. "=" .. v end
  -- __index installed in the middle of the traversal
  local m = {1, 2, 3}
  for i, v in ipairs(m) do
    o[#o + 1] = i .. "=" .. v
    if i == 2 then setmetatable(m, {__index = function (_, k)
      if k < 6 + it % 3 then return -k end end}) end
  end
  -- __index removed in the middle
  local r = setmetatable({1}, {__index = function (_, k) if k < 5 then return k end end})
  for i, v in ipairs(r) do
    o[#o + 1] = i .. "=" .. v
    if i == 3 then getmetatable(r).__index = nil end
  end
  return table.concat(o, " ")
end)

-- the table modified during the traversal
case("modify", function (it)
  local o = {}
  local t = {1, 2, 3, 4, 5, 6}
  for i, v in ipairs(t) do
    o[#o + 1] = i .. "=" .. v
    if i == 2 then t[4] = nil end
  end
  local g = {1}
  for i, v in ipairs(g) do  -- grows: array part rehashed under the loop
    o[#o + 1] = v
    if i < 40 then g[#g + 1] = v * 2 % 1000 + it end
  end
  local s = {1, 2, 3, 4, 5}
  for i, v in ipairs(s) do
    o[#o + 1] = i .. "/" .. tostring(v)
    if i == 1 then table.remove(s, 1) end
  end
  local z = {1, 2, 3}
  for i, v in ipairs(z) do
    o[#o + 1] = i .. "." .. v
    if i == 2 then for k = 1, 3 do z[k] = nil end; z[3] = "x"; z[4] = "y" end
  end
  return table.concat(o, " ")
end)

-- the iterator replaced or wrapped, or another C function as iterator
case("replaced", function ()
  local o = {}
  local ip = ipairs
  local ipairs = function (t) return next, t, nil end
  for k, v in ipairs({7}) do o[#o + 1] = k .. "=" .. v end
  local wrapped = function (t)
    local f, s, c = ip(t)
    return function (s, c) local i, v = f(s, c); if i then return i, v .. "!" end end, s, c
  end
  for i, v in wrapped({"a", "b"}) do o[#o + 1] = i .. "=" .. v end
  local t = {3, 1, nil}
  for a, b in rawget, t, 1 do o[#o + 1] = tostring(a) .. "," .. tostring(b) end
  local fake = function (s, c) if c < 3 then return c + 1, s[c + 1] end end
  for i, v in fake, {"p", "q", "r", "s"}, 0 do o[#o + 1] = i .. "=" .. tostring(v) end
  return table.concat(o, " ")
end)

-- the triple by hand: control values of every kind, the hash part, wrap
case("triple", function ()
  local o = {}
  local f = ipairs({})
  local t = {"a", "b", "c", [0] = "zero", [-1] = "m1", [mi] = "min"}
  for i, v in f, t, 0 do o[#o + 1] = i .. v end
  for i, v in f, t, 1.0 do o[#o + 1] = math.type(i) .. i .. v end
  for i, v in f, t, "1" do o[#o + 1] = math.type(i) .. i .. v end
  for i, v in f, t, -2 do o[#o + 1] = i .. v end
  for i, v in f, t, ma do o[#o + 1] = i .. v end
  for i, v in f, t, 3 do o[#o + 1] = "never" end
  local ok, e = pcall(function () for i, v in f, t, 1.5 do end end)
  o[#o + 1] = tostring(e)
  ok, e = pcall(function () for i, v in f, t, "x" do end end)
  o[#o + 1] = tostring(e)
  ok, e = pcall(function () for i, v in f, t do end end)
  o[#o + 1] = tostring(e)
  return table.concat(o, " ")
end)

-- a state that is not a table: errors and the string metatable
case("nontable", function (it)
  local o = {}
  for _, s in ipairs({"nil", "1", "true", "function () end"}) do
    local ok, e = pcall(load("for i, v in ipairs(" .. s .. ") do end"))
    o[#o + 1] = tostring(e)
  end
  local ok, e = pcall(ipairs)
  o[#o + 1] = tostring(e)
  for i, v in ipairs("abc") do o[#o + 1] = "never" end
  local smt = getmetatable("")
  local old = smt.__index
  smt.__index = function (s, k)
    if type(k) == "number" then return s:byte(k) end
    return old[k]
  end
  for i, b in ipairs("abc" .. it % 2) do o[#o + 1] = i .. "=" .. b end
  smt.__index = old
  return table.concat(o, " ")
end)

-- the control variable is read-only (a compile error)
print("assign", load("for i, v in ipairs({}) do i = 1 end"))

-- nested loops, break and goto out of them
case("nested", function ()
  local o = {}
  local m = {{1, 2}, {3, nil, 5}, {}, {6}}
  for i, row in ipairs(m) do
    for j, v in ipairs(row) do o[#o + 1] = i .. j .. v end
  end
  for i, v in ipairs({1, 2, 3, 4}) do
    if v == 3 then break end
    o[#o + 1] = "b" .. i
  end
  for i, row in ipairs(m) do
    for j, v in ipairs(row) do
      if v == 3 then goto out end
      o[#o + 1] = "g" .. v
    end
  end
  ::out::
  for i, v in ipairs({10, 20, 30}) do
    local f = function () return i + v end  -- fresh upvalues per iteration
    o[#o + 1] = f()
    if i == 2 then goto skip end
  end
  ::skip::
  return table.concat(o, " ")
end)

-- yields and errors in the body
case("yield", function (it)
  local co = coroutine.wrap(function (t)
    local s = 0
    for i, v in ipairs(t) do
      s = s + v
      coroutine.yield(i, v, s)
    end
    return "done", s
  end)
  local o = {}
  local t = {5, 6, 7}
  local r = {co(t)}
  while r[1] ~= "done" do o[#o + 1] = table.concat(r, ","); r = {co()} end
  o[#o + 1] = table.concat(r, ",")
  local ok, e = pcall(function ()
    for i, v in ipairs({1, 2, 3}) do if i == 2 + it % 2 then error("at " .. i) end end
  end)
  o[#o + 1] = tostring(e)
  ok, e = pcall(function ()
    for i, v in ipairs({1, 2, "x"}) do local z = v + 1 end
  end)
  o[#o + 1] = tostring(e)
  return table.concat(o, " ")
end)

-- hooks set in the body: the iterator's calls show in a call hook
case("hook", function ()
  local o = {}
  local calls = 0
  for i, v in ipairs({1, 2, 3, 4, 5, 6}) do
    if i == 2 then
      debug.sethook(function (ev)
        local info = debug.getinfo(2, "nS")
        if info.what == "C" then calls = calls + 1 end
      end, "c")
    elseif i == 5 then
      debug.sethook()
    end
    o[#o + 1] = v
  end
  o[#o + 1] = calls
  local lines = 0
  for i, v in ipairs({1, 2, 3}) do
    if i == 1 then debug.sethook(function () lines = lines + 1 end, "l") end
  end
  debug.sethook()
  o[#o + 1] = lines
  return table.concat(o, " ")
end)

-- the real call allocates a CallInfo in a fresh coroutine and grows the
-- stack below a deep frame: the memory count shows both (not with the
-- harness: memory counts)
collectgarbage("stop")
do
  local f, s, c = ipairs({1, 2})
  local body = function () for i, v in f, s, c do end end
  local b = collectgarbage("count")
  coroutine.resume(coroutine.create(body))
  local r = {math.tointeger((collectgarbage("count") - b) * 1024)}
  local function g () return 1 end
  for k = 0, 36, 3 do
    local locs = {}
    for i = 1, k do locs[#locs + 1] = "local a" .. i .. " = " .. i end
    local fn = assert(load(("local g, f, s, c = ... return function () g() %s for i, v in f, s, c do end end")
                          :format(table.concat(locs, " "))))(g, f, s, c)
    local b = collectgarbage("count")
    coroutine.resume(coroutine.create(fn))
    r[#r + 1] = math.tointeger((collectgarbage("count") - b) * 1024)
  end
  print("mem", table.concat(r, " "))
end
collectgarbage("restart")

-- "C stack overflow" raised by the iterator's call at the limit
do
  local t = {1, 2}
  local depth = 0
  local function f (d)
    local n = 0
    for i, v in ipairs(t) do n = n + v end
    depth = d
    return pcall(f, d + 1)
  end
  local function last (ok, ...)
    if ok then return last(...) end
    return ...
  end
  print("ccalls", last(f(1)), depth)
end
