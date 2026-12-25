-- generic 'for' over 'next' ('pairs'), computed by TFORCALL's helper when its
-- guards hold (luaJ_h_tforcall, ljit_r_call.c; points t1.next.*, t1.cframe.*).
-- Keys in the array part and integer keys come in the same order in every run
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function where (e) return (tostring(e):gsub("0x%x+", "PTR"):gsub("\n%s*", "|")) end

-- holes, false, one and three variables, integer keys in the hash part
case("order", function ()
  local o = {}
  for k, v in pairs({1, 2, nil, 4, false}) do o[#o + 1] = k .. "=" .. tostring(v) end
  for k in pairs({"a", "b", x = 1}) do o[#o + 1] = k end
  for k, v, x in pairs({"a", "b"}) do o[#o + 1] = k .. v .. tostring(x) end
  for k, v, x, y in next, {[100] = 1, [200] = 2} do o[#o + 1] = k .. v .. tostring(x) .. tostring(y) end
  for k in next, {} do o[#o + 1] = "never" end
  for k, v in next, {5, 6, 7}, 2 do o[#o + 1] = k .. ":" .. v end   -- from the middle
  o[#o + 1] = select(2, pcall(function () for k, v in next, {5, 6, 7}, 1.0 do o[#o + 1] = k .. ":" .. v end end))
  return table.concat(o, " ")
end)

-- the table changes in the loop: values set and removed (allowed), a
-- collection that kills their keys, the table that becomes another
case("changed", function ()
  local n, t = 0, {}
  for i = 1, 20 do t[i] = i; t[i * 1000] = i; t["k" .. i] = i; t[{}] = i; t[print] = 1 end
  for k, v in pairs(t) do
    t[k] = nil; n = n + v
    if n % 7 == 0 then collectgarbage() end
  end
  local u, s = {1, 2, 3, a = 4}, 0
  for k, v in pairs(u) do u[k] = v * 2; s = s + v end
  for k, v in pairs(u) do s = s + v; u = {} end
  return n, next(t), s
end)

-- a key that is no longer there, or never was: the error comes from 'next'
local function nokey (t, bad)
  local n = 0
  for k, v in next, t do
    n = n + 1
    if n == 2 then debug.setlocal(1, 7, bad) end    -- (k)
    if n > 5 then return "no error" end
  end
  return n
end
for _, bad in ipairs{"absent", 77, 1.5, 0/0, true} do
  case("nokey " .. tostring(bad):gsub("-nan", "nan"), function ()
    return where(select(2, xpcall(nokey, debug.traceback, {1, 2, 3, a = 1}, bad)))
  end)
end
case("newkeys", function (it)
  local t = {}
  for i = 1, 4 do t[i * 100] = i end
  local ok, e = xpcall(function ()
    for k, v in pairs(t) do
      t[k] = nil
      for i = 1, 40 do t[i * 1000 + k] = i end
      collectgarbage()
    end
  end, debug.traceback)
  return ok, ok or where(e):match("invalid key to 'next'|stack traceback:|%[C%]: in [^|]*")
end)

-- other C functions, and 'next' with a state that is no table
case("other", function ()
  local o = {}
  local t = {3, 1, nil}
  for a, b in rawget, t, 1 do o[#o + 1] = tostring(a) .. "," .. tostring(b) end
  for a in rawlen, {} do o[#o + 1] = a; break end
  for _, s in ipairs{"nil", "1", "'s'", "print", "io.stdout"} do
    o[#o + 1] = where(select(2, xpcall(load("for k, v in next, " .. s .. " do end", "=x"), debug.traceback)))
  end
  return table.concat(o, " ")
end)

-- 'next' and 'pairs' replaced, '__pairs'
case("replaced", function ()
  local o, realnext, realpairs = {}, next, pairs
  local function scan (t) for k, v in pairs(t) do o[#o + 1] = tostring(k) .. "=" .. tostring(v) end end
  local mt = {__pairs = function (t) return function (s, k) k = (k or 0) + 1; if k < 3 then return k, -k end end, t end}
  scan{1, 2}
  scan(setmetatable({1, 2, 3}, mt))
  next = function () o[#o + 1] = "mine" end
  scan{3}
  for k in next, {1} do end
  next = realnext
  pairs = ipairs; scan{4, nil, 5}; pairs = realpairs
  scan{6}
  local f = realnext
  for k, v in f, {7, 8} do o[#o + 1] = k .. v; f = print end
  return table.concat(o, " ")
end)

-- all variables of the function that indexes the result ('__index' is called above
-- its frame), the hidden ones of the loop too; other slots are free for regions
local function slots (o)
  return setmetatable({}, {__index = function (_, tag)
    for i = 1, 60 do
      local n, v = debug.getlocal(2, i)
      if n == nil then break end
      o[#o + 1] = n:find("^%(.*temporary%)") and "." or
                  (type(v) == "function" or type(v) == "table") and type(v) or tostring(v)
    end
    o[#o + 1] = tag
  end})
end
case("dead", function ()
  collectgarbage("stop")  -- (a collection clears the slots above the top)
  local o = {}
  local function f (t, n, S)
    local x
    for k in next, t do x = S.one end
    x = S.end1
    for k, v in next, t do x = S.two end
    x = S.end2
    for k, v, w, y in next, t do x = S.four end
    x = S.end4
  end
  f({10, 20, 30}, 2, slots(o))
  collectgarbage("restart")
  return table.concat(o, " ")
end)

-- closures of the variables, breaks, yields in the body
case("body", function ()
  local fs, o = {}, {}
  for k, v in pairs{5, 6, 7} do fs[k] = function () v = v + 1; return k * v end end
  for i = 1, 3 do o[i] = fs[i]() + fs[i]() end
  local co = coroutine.wrap(function (t) for k, v in pairs(t) do coroutine.yield(k + v) end return "end" end)
  for i = 1, 4 do o[#o + 1] = co({1, 2, 3}) end
  for k, v in pairs{1, 2, 3} do if k == 2 then goto out end end
  ::out::
  return table.concat(o, " ")
end)

-- hooks set in the body see the calls of the iterator
case("hook", function ()
  local n, names = 0, {}
  for k, v in pairs{1, 2, 3, 4, 5, 6} do
    if k == 2 then
      debug.sethook(function (ev) if debug.getinfo(2, "f").func == next then n = n + 1 end end, "cr")
    elseif k == 5 then debug.sethook() end
  end
  return n
end)

-- "C stack overflow" raised by the iterator's call at the limit
do
  local t = {1, 2}
  local depth = 0
  local function f (d)
    local n = 0
    for i, v in pairs(t) do n = n + v end        -- (pairs has made a CallInfo)
    depth = d
    return pcall(f, d + 1)
  end
  local function last (ok, ...)
    if ok then return last(...) end
    return ...
  end
  print("ccalls", last(f(1)), depth)
end
