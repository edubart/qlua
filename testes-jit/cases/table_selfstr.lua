-- SELF with a string receiver ('s:sub(i, j)'): the inline path through
-- the string metatable's __index table (ljit_s_table.c t_selfstr) must
-- fall back whenever the metatable, its __index or the method changes.
-- Mutants: t1.strself.isstr (number receiver), t1.strself.idxtag
-- (__index a function), t1.strself.idxkey (another key with a table
-- value at the cached node), t1.strself.nonempty and t1.strself.absent
-- (method removed, found through string's own metatable).  Every result
-- of every iteration is printed.
local smt = getmetatable("")
local strlib = string

local function m(s, i)  -- one SELF site per method, all on 's'
  local a = s:sub(i, i + 2)
  local b = s:byte(i)
  local c = s:len()
  local ok, d = pcall(function () return s:upper() end)
  return a, b, c, ok, d
end

local function q(s)  -- one site for every probe below
  return pcall(function () return s:probe() end)
end

local function n(x)  -- a non-string, non-table receiver
  local ok, e = pcall(function () return x:len() end)
  return tostring(ok) .. ":" .. tostring(e)
end

local long = string.rep("xyz", 20)  -- long-string receiver
for it = 1, 120 do
  local s = (it % 3 == 0) and long or ("s" .. it .. "abc")
  -- phases change the string metatable and library under the hot sites
  if it == 20 then smt.__index = function (_, k) return function (self)
      return "fn:" .. k .. ":" .. #self end end
  elseif it == 30 then smt.__index = strlib
  elseif it == 40 then debug.setmetatable("", {__index = strlib})
  elseif it == 50 then
    debug.setmetatable("", {foo = {sub = function () return "fake" end,
                                   byte = function () return -1 end,
                                   len = function () return -2 end,
                                   upper = function () return "FAKE" end,
                                   probe = function () return "fakeprobe" end}})
  elseif it == 55 then debug.setmetatable("", smt)
  elseif it == 60 then strlib.probe = function (self) return "probe" .. #self end
  elseif it == 70 then
    setmetatable(strlib, {__index = function (_, k)
      return function (self) return "dyn:" .. k end end})
  elseif it == 75 then strlib.probe = nil
  elseif it == 85 then setmetatable(strlib, nil)
  elseif it == 90 then smt.__index = {sub = function () return "other" end,
                                      byte = strlib.byte, len = strlib.len}
  elseif it == 95 then smt.__index = strlib
  elseif it == 100 then debug.setmetatable("", nil)
  elseif it == 105 then debug.setmetatable("", smt)
  end
  print(it, pcall(m, s, it % 4 + 1))
  print(it, q(s))
  print(it, n(it), n(it + 0.5), n(nil), n(true))
end
print(getmetatable("") == smt, smt.__index == strlib)
