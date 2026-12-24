-- hooks around and inside metamethods: every event, in order, with names,
-- lines and transferred values; hooks set and removed by the metamethod
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot, forms, make = M.hot, M.forms, M.make
local getinfo, sethook = debug.getinfo, debug.sethook

local log
local function hook (ev, line)
  local i = getinfo(2, "nSltr")
  log[#log + 1] = ev .. ":" .. (line or i.currentline) .. ":" .. i.short_src:sub(-12) ..
    ":" .. tostring(i.name) .. ":" .. i.namewhat .. (i.istailcall and ":tail" or "") ..
    ":" .. i.ftransfer .. "+" .. i.ntransfer
end
local function counter () log[#log + 1] = tostring(getinfo(2, "l").currentline) end

for _, form in ipairs(forms) do
  local mt = {}
  local function target (a, b)
    return form.name == "selfkey" and type or 1
  end
  mt[form.ev] = function (a, b)
    local c = a
    return form.name == "selfkey" and type or 1
  end
  local o = setmetatable({}, mt)
  local f = make(form, o, setmetatable({}, mt))
  local function run (mask, count)
    log = {}
    sethook(mask == "" and counter or hook, mask, count)
    f(3)
    sethook()
    return table.concat(log, " ")
  end
  hot(form.name .. " plain", function () return f(5) end, 40)
  hot(form.name .. " crl", function () return run("crl") end, 5)
  hot(form.name .. " count1", function () return run("", 1) end, 5)
  hot(form.name .. " count7", function () return run("", 7) end, 5)
  mt[form.ev] = function (a, b) return target(a, b) end
  hot(form.name .. " tail", function () return run("cr") end, 5)
  mt[form.ev] = function (...) return (target(...)) end
  hot(form.name .. " vararg", function () return run("crl") end, 5)
end

-- set, changed and removed inside the metamethod, in the middle of a loop
for _, form in ipairs(forms) do
  for _, mask in ipairs{"l", "c", "r", ""} do
    local mt, n = {}, 0
    mt[form.ev] = function (a, b)
      n = n + 1
      if n == 5 then sethook(mask == "" and counter or hook, mask, mask == "" and 1 or 0) end
      if n == 7 then sethook() end
      return form.name == "selfkey" and type or 1
    end
    local f = make(form, setmetatable({}, mt), setmetatable({}, mt))
    hot(form.name .. " inside " .. mask, function ()
      n, log = 0, {}
      f(9)
      return table.concat(log, " ")
    end, 20)
  end
end

-- a hook that changes the operands, or raises an error, during the metamethod
local V = {__add = function (a, b)
  local r = b
  r = r + 1
  return r
end}
local v = setmetatable({}, V)
local function sum (n) local s = 0 for i = 1, n do s = s + (v + i) end return s end
hot("hook setlocal", function (it)
  if it > 30 then
    sethook(function (ev, line)
      if getinfo(2, "f").func == V.__add and debug.getlocal(2, 3) == "r" then
        debug.setlocal(2, 3, 0.5)
      end
    end, "l")
  end
  local s = sum(10)
  sethook()
  return s
end)
hot("hook error", function (it)
  local n = 0
  if it > 30 then
    sethook(function () n = n + 1; if n == 9 then error("from hook") end end, "l")
  end
  local ok, s = pcall(sum, 10)
  sethook()
  return ok, s
end)
hot("hook return error", function (it)
  if it > 30 then
    sethook(function ()
      if getinfo(2, "f").func == V.__add then error("at return", 2) end
    end, "r")
  end
  local ok, s = xpcall(sum, debug.traceback, 10)
  sethook()
  return ok, s
end)
-- the same hook in a coroutine only
hot("hook coroutine", function (it)
  log = {}
  local co = coroutine.create(sum)
  sethook(co, hook, "crl")
  local _, s = coroutine.resume(co, 2)
  return s, sum(3), table.concat(log, " ")
end, 40)
