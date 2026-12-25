-- string.format without a C frame ('f_format', ljit_r_lib.c): each guard
-- (mutation points t1.lib.fmt.*), the formats it takes, and those it must
-- leave to the library.  Dead slots: call_intr_deadslots.lua; CallInfo and
-- stack room: call_intr_stackci.lua; random formats: fuzzgen_str.lua.
local harness = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local function deep (n) if n > 0 then deep(n - 1) end return n end  -- makes CallInfos
local function case (name, f)
  harness(name, function () deep(8) return f() end)
end
local fmt = string.format
local mini, maxi = math.mininteger, math.maxinteger
local function all (f, ...)   -- 'f' with each of the values
  local r = {}
  for i = 1, select("#", ...) do
    local s = fmt(f, (select(i, ...)))
    r[i] = s
  end
  return "[" .. table.concat(r, "][") .. "]"
end

-- integers, strings and '%%'
for _, f in ipairs{"%d", "%5d", "%-5d", "%05d", "%0d", "%-d", "%2d", "%99d", "%-99d", "%099d", "%i"} do
  case(f, function () return all(f, 0, 1, -1, 42, -42, 12345, -12345, 123456, maxi, mini, mini + 1) end)
end
case("mix", function () local s = fmt("%s=%d%%, %s;%%%05d%s", "a\0b", 7, "", -3, "\n") return s end)
case("empty", function () local a, b = fmt(""), fmt("no items") return a, b, #a end)
case("percent", function () local s = fmt("%%%%d%%") return s end)
case("extra", function () local s = fmt("%d", 1, 2, {}) return s end)
case("method", function () local s = ("%s-%d"):format("x", 3) return s end)
case("results", function () local a, b, c = fmt("%d", 1) return a, b, c end)
case("tail", function () return fmt("%s|%d", "t", 3) end)

-- formats of the library
for _, f in ipairs{"%+d", "% d", "%.3d", "%-05d", "%0-5d", "%005d", "%--5d", "%5.2d", "%x", "%c", "%5s", "%.2s", "%-5s|", "%q",
                   "%f", "%.f", "%.2f", "%5.1f", "%.2e", "%.3g", "%g", "%a", "%u"} do
  case(f, function () return pcall(fmt, f, 77) end)
  case(f, function () local s = fmt(f, 77) return s end)
end
-- and its errors
for _, f in ipairs{"%", "%d%", "%5", "%.", "%.2", "%y", "%100d", "%123.2f", "%.100f", "%5%", "%-", "%0", "%\0", "%5.2",
                   "%0000000000000000000000000000d", "%ld", "%.2lf", "%s%s", "%d %d", "%.1f%.1f", "%d%%%d"} do
  case("err " .. f:gsub("%z", "0"), function () local s = fmt(f, 1) return s end)
end

-- guards: arguments (a missing one has a value left in its slot)
case("arg.d", function () do local a, b, c, d, e = 1, 2, 3, 4, 5 end local s = fmt("%d%d", 1) return s end)
case("arg.s", function () do local a, b, c, d, e = "1", "2", "3", "4", "5" end local s = fmt("%s") return s end)
case("arg.f", function () do local a, b, c, d, e = 1.5, 2.5, 3.5, 4.5, 5.5 end local s = fmt("%.1f") return s end)
case("type.f", function () local s = fmt(12) return s end)
case("type.none", function () do local a, b, c = "x", "x", "x" end local s = fmt() return s end)
case("type.s", function () local s = fmt("%s %s %s %s", 12, 1.5, nil, true) return s end)
case("type.stab", function () local s = fmt("%s", setmetatable({}, {__tostring = function () return "TS" end})) return s end)
case("type.sname", function () local s = fmt("%s", setmetatable({}, {__name = "N"})) return (s:gsub("%f[%w]0[x0]%x%x%x%x+", "")) end)
case("type.serr", function () local s = fmt("%s", setmetatable({}, {__tostring = function () return 1 end})) return s end)
case("type.d", function () local s = fmt("%d %d", 3.0, "10") return s end)
case("type.dfrac", function () local s = fmt("%d", 3.5) return s end)
case("type.dstr", function () local s = fmt("%d", "x") return s end)
case("type.dnil", function () local s = fmt("%d", nil) return s end)
case("type.dtiny", function () local s = fmt("%d", 5e-324) return s end)
case("type.fl", function () local s = fmt("%.2f", "1.25") return s end)
case("type.flbad", function () local s = fmt("%.2f", "x") return s end)
case("type.flbool", function () local s = fmt("%.2f", true) return s end)
case("order", function () local s = fmt("%d %s", "bad", setmetatable({}, {__tostring = function () error("not called") end})) return s end)

-- '%s' of a string with '__tostring' in the metatable of strings
do
  local mt = getmetatable("")
  local n = 0
  for round = 1, 2 do
    mt.__tostring = function (s) n = n + 1 return "<" .. s:upper() .. ">" end
    case("meta", function () local s = fmt("%s-%d-%s", "ab", 1, "c") return s end)
    mt.__tostring = nil
    case("meta off", function () local s = fmt("%s-%d-%s", "ab", 1, "c") return s end)
  end
  print("meta calls", n)
  debug.setmetatable("", nil)
  case("no meta", function () local s = fmt("%s", "ab") return s end)
  debug.setmetatable("", mt)
end

-- limits of the buffer: results around LUAL_BUFFERSIZE, long items
for _, n in ipairs{0, 39, 40, 41, 600, 603, 604, 605, 903, 904, 905, 1020, 1023, 1024, 1025, 3000} do
  local s0 = ("x"):rep(n)
  case("buf " .. n, function ()
    local a, b, c, d = fmt("%s", s0), fmt("%s%d", s0, 5), fmt("%d%s", 5, s0), fmt("%s%.1f%%", s0, 0.5)
    return #a, #b, #c, #d, b:sub(-3), c:sub(1, 3), d:sub(-5)
  end)
end
do
  local big = ("y"):rep(3000000)   -- leaves any mapping
  local lit = ("z"):rep(2000000)
  for i = 1, 4 do
    deep(8)
    local s = fmt("%s", big) print("big", #s)
    s = fmt(lit) print("lit", #s)
    s = fmt(lit .. "%d", 5) print("lit", #s, s:sub(-3))
    local ones = {} for k = 1, 200 do ones[k] = k end
    s = fmt(("%99d"):rep(200), table.unpack(ones)) print("wide", #s, s:sub(-3))
  end
end

-- the memory of the result, at the limit of the short strings and of the
-- buffer (over it, a box), and of a refused call
do
  local a, b = ("a"):rep(37), ("b"):rep(600)
  local fs = {
    function (i) local s = fmt("%s%d", a, i) return s end,
    function (i) local s = fmt("%s%d%d", a, i, 1) return s end,
    function (i) local s = fmt("%s%d", b, i) return s end,
    function (i) local s = fmt("%s%s%d", b, b, i) return s end,
    function (i) local s = fmt("%.3f %d", i / 8, i) return s end,
    function (i) local s = fmt("%d %.3e", i, i / 8) return s end,  -- a box
    function (i) local s = fmt("%d %x", i, i) return s end,
  }
  for _, f in ipairs(fs) do for i = 100, 200 do deep(8) f(i) end end
  collectgarbage("incremental"); collectgarbage(); collectgarbage("stop")
  local r = {}
  for k, f in ipairs(fs) do
    for i = 100, 104 do f(i) end
    local m = collectgarbage("count")
    for i = 300, 309 do f(i) end
    r[k] = math.tointeger((collectgarbage("count") - m) * 1024)
  end
  collectgarbage("restart")
  print("memory", table.concat(r, " "))
end

-- a pending finalizer runs although 'format' is the only GC point
do
  local where
  for round = 1, 3 do
    collectgarbage(); deep(8)
    local inside = true
    setmetatable({}, {__gc = function () where = inside and "inside" or "after" end})
    for i = 1, 400000 do local s = fmt("%d:%s", i, "k") end
    inside = false
    collectgarbage()
    print("gc", where)
  end
end

