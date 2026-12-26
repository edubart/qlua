-- Library functions called without a C frame (ljit_r_lib.c): one test (or
-- more) for each guard, that is, a call the fast version must refuse, or
-- something it must do besides the result.  Nothing here depends on the
-- string-hash seed or on addresses: without its guard a call gives another
-- value or no error, or it crashes.  Mutation points t1.lib.*
-- (testes-jit/mutate.sh); dead slots: call_intr_deadslots.lua; CallInfo
-- and stack room: call_intr_stackci.lua; hooks: asynchook.lua.
local harness = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- an error frees unused CallInfos, and without one the fast version is
-- not tried: make some before each call
local function deep (n) if n > 0 then deep(n - 1) end return n end
local function case (name, f)
  harness(name, function () deep(8) return f() end)
end
local concat, unpack = table.concat, table.unpack
local insert, remove = table.insert, table.remove
local byte, char, lower, upper = string.byte, string.char, string.lower, string.upper
local min, max = math.min, math.max
local tiny = 5e-324  -- as an integer, its bits are 1: k * tiny gives k

local function all (t) return unpack(t, 1, 6) end

-- argument counts: the slot of a missing argument still holds a value
-- the function would accept (from the locals of the block before)
case("n0.concat", function () do local a, b, c = {"x"}, {"x"}, {"x"} end local s = concat() return s end)
case("n0.lower", function () do local a, b, c = "ABC", "ABC", "ABC" end local s = lower() return s end)
case("n0.remove", function () local s = rawequal({1, 2}, {1, 2}) s = remove() return s end)
case("n0.min", function () do local a, b, c = 1, 2, 3 end local s = min() return s end)
case("n0.ipairs", function () do local a, b, c = {}, {}, {} end local f, s, i = ipairs() return type(s), i end)
case("ipairs", function () local t = {} local f, s, i, x = ipairs(t, 5) return f == ipairs(1), s == t, i, x, select(2, ipairs(nil)) end)
case("ipairs.one", function () local f = ipairs({}) local r = {} for i, v in ipairs({7, 8, nil, 9}) do r[i] = v end return f({5}, 0), #r end)
case("n0.type", function () do local a, b, c = 1, 2, 3 end local s = type() return s end)
case("n0.getmetatable", function () do local a, b, c = "x", "y", "z" end local s = getmetatable() return type(s) end)
case("n1.rawget", function () do local a, b, c = {7}, {7}, {7} end local s = rawget({5}) return s end)
case("n3.rawget", function () local s = rawget({5, 6}, 1, 2) return s end)
case("n0.next", function () do local a, b, c = {7}, {7}, nil end local s = next() return s end)
case("n3.next", function () local k, v = next({5, 6}, 1, 2) return k, v end)
case("key.next", function () local k, v = next({5, 6}, "x") return k, v end)
case("n1.setmetatable", function () do local a, b, c = {}, {}, {} end local s = setmetatable({}) return type(s) end)
case("n4.concat", function () local s = concat({"a", "b", "c"}, ",", 2, 3) return s end)
case("n1.insert", function () local t = {1, 2, nil, nil} insert(t) return #t end)
case("n4.insert", function () local t = {1, 2, nil, nil} insert(t, 1, 2, 3) return #t end)
case("n3.setmetatable", function () local t, mt = {}, {} local r = setmetatable(t, mt, 1) return r == t, r == mt end)

-- argument types
case("type.concat", function () local s = concat(1) return s end)
case("type.unpack", function () local s = unpack("abc") return s end)
case("type.remove", function () local s = remove(1) return s end)
case("type.insert", function () insert(1, 2) end)
case("type.setmt1", function () local s = setmetatable(1, {}) return s end)
case("type.setmt2", function () local s = setmetatable({}, 1) return s end)
case("type.setmtnil", function () local t = {} local r = setmetatable(t, nil) return r == t, getmetatable(t) end)
case("type.lower", function () local s, u = lower(12), upper(1.5) return s, u end)
case("type.byte", function () local a, b = byte(123, 1, 2) return a, b end)
case("type.sep", function () local s = concat({"a", "b"}, 1) return s end)
case("type.elem", function () local s = concat({"a", 1, "b", 2.5}) return s end)
case("type.elembad", function () local s = concat({"a", true}) return s end)
case("type.char", function () local s = char(66, 65 * tiny) return s end)
case("type.charstr", function () local s = char(65, "66") return s end)
case("type.minbool", function () local r = max(true, true, true) return r end)
case("type.minstr", function () local r = min("b", "a", "c") return r end)
case("type.minint", function () local r, s = min(5, 4.5, 6), max(1, 2.5, 2) return r, s end)
case("type.minflt", function () local r, s = min(1.5, 2, 3.5), max(1.5, 2, 0.5) return r, s end)
case("type.minnan", function () local n = 0/0 local r, s = min(1.0, n, 2.0), max(1.0, n, 2.0) return r, s, (min(n, 1.0, 2.0)) ~= n end)

-- positions that are not integers
case("pos.unpacki", function () return unpack({7, 8, 9}, tiny) end)
case("pos.unpackj", function () return unpack({7, 8, 9}, 1, 2 * tiny) end)
case("pos.unpacks", function () return unpack({7, 8, 9}, "2", 3.0) end)
case("pos.remove", function () local r = remove({7, 8, 9}, tiny) return r end)
case("pos.insert", function () local t = {7, 8, nil} insert(t, tiny, 5) return all(t) end)
case("pos.bytei", function () local a, b = byte("abc", tiny, 2) return a, b end)
case("pos.bytej", function () local a, b = byte("abc", 1, 2 * tiny) return a, b end)
case("pos.byteneg", function () local a, b, c = byte("abcd", -3, -1) return a, b, c end)
case("pos.bytenegj", function () local a, b, c, d = byte("abcd", 1, -2) return a, b, c, d end)
case("pos.bytezero", function () local a, b, c = byte("abcd", 0, 2) return a, b, c end)
case("pos.byteend", function () local a, b, c = byte("abcd", 4, 9) return a, b, c end)
case("pos.byteout", function () local a, b, c = byte("abcd", 5, 9) return a, b, c end)

-- metatables
local M = {__index = function (_, k) return "i" .. k end, __len = function () return 3 end,
           __newindex = function (t, k, v) rawset(t, k, tostring(v) .. "!") end}
case("meta.concat", function () local s = concat(setmetatable({"a"}, M), ",") return s end)
case("meta.unpack", function () return unpack(setmetatable({"a"}, M)) end)
case("meta.remove", function () local t = setmetatable({"a", nil, nil}, M) local r = remove(t, 1) return r, rawget(t, 1), rawget(t, 2), rawget(t, 3) end)
case("meta.insert", function () local t = setmetatable({"a", nil, nil, nil}, M) insert(t, "v") return rawget(t, 2), rawget(t, 4) end)
case("meta.setmt", function () local t = setmetatable({}, {__metatable = "no"}) setmetatable(t, {}) end)
case("meta.setmt2", function () local t = setmetatable({}, {}) local m = {} setmetatable(t, m) return getmetatable(t) == m end)

-- array bounds and ranges
case("array.concat", function () local s = concat({[1] = "a", [2] = "b"}) return s end)
case("array.unpack", function () return unpack({[1] = "a", [2] = "b"}) end)
case("array.unpackholes", function () do local a, b, c, d, e, f, g = 1, 2, 3, 4, 5, 6, 7 end return unpack({nil, "a", nil}, 0, 5) end)
case("array.remove", function () local t = {[1] = "a", [2] = "b"} local r = remove(t, 1) return r, all(t) end)
case("array.insert", function () local t = {} insert(t, "a") insert(t, 1, "b") return all(t) end)
case("range.remove", function () local r = remove({1, 2, 3}, 9) return r end)
case("range.removeend", function () local t = {1, 2, 3} local r = remove(t, 4) return r, all(t) end)
case("range.removenil", function () local r = remove({}) return r end)
case("range.insert", function () local t = {1, 2, nil} insert(t, 0, 5) return all(t) end)
case("range.insertend", function () local t = {1, 2, nil, nil} insert(t, 4, 5) return all(t) end)
case("range.char", function () local s = char(65, 256) return s end)
case("range.charneg", function () local s = char(65, -191) return s end)
case("moved.remove", function () local t = {1, "b", 2.5, false, nil} local r = remove(t, 2) return r, all(t) end)
case("moved.insert", function () local t = {1, "b", 2.5, nil} insert(t, 2, false) return all(t) end)

-- limits: buffers and the stack (big enough to leave any mapping)
local bigs, bytes = string.rep("A", 300000), {}
for i = 1, 200000 do bytes[i] = 65 end
local function sum (s) return #s, s:sub(1, 3), s:sub(-3) end
local function once (name, f)
  print(name, pcall(function () deep(8) return f() end))
end
for i = 1, 3 do
  once("limit.concat", function () local s = concat({bigs, "b"}, "-") return sum(s) end)
  once("limit.sep", function () local s = concat({"a", "b"}, bigs) return sum(s) end)
  once("limit.lower", function () local s = lower(bigs) return sum(s) end)
  for _, n in ipairs{1025, 1100, 3000} do
    once("limit.char", function ()
      local s = select("#", unpack(bytes, 1, n + 100))  -- room in the stack
      s = char(unpack(bytes, 1, n))
      return sum(s)
    end)
  end
  once("limit.char", function () local s = char(unpack(bytes)) return sum(s) end)
  once("limit.unpack", function () local a = unpack({1}, 1, 10000000) return a end)
  once("limit.unpackmax", function () local a = unpack({1}, math.mininteger, math.maxinteger) return a end)
end
once("limit.unpackwrap", function () return unpack({}, math.maxinteger - 1, math.maxinteger) end)
bigs = string.rep("A", 5000000)
for i = 1, 3 do
  once("limit.byte", function () local a = byte(bigs, 1, 5000000) return a end)
end
bigs, bytes = nil, nil

-- the memory of a string at the buffer's limit (over it, a box)
do
  local a, b, c = ("a"):rep(500), ("b"):rep(523), ("c"):rep(524)
  local function f (x) local s = concat({x, a}, "-") return s end
  for i = 1, 100 do f(b); f(c) end
  collectgarbage(); collectgarbage("stop")
  local r = {}
  for i, x in ipairs{b, c, b, c} do
    local m = collectgarbage("count")
    local l = #f(x)
    r[i] = l .. ":" .. (collectgarbage("count") - m) * 1024
  end
  collectgarbage("restart")
  print("memory", concat(r, " "))
end

-- GC debt: a loop whose only GC point is the call runs a pending
-- finalizer inside the loop
do
  local parts = {("p"):rep(20), ("q"):rep(30)}
  local up = ("U"):rep(10)
  local inside, where
  local function loop (name, f)
    collectgarbage(); deep(8)
    setmetatable({}, {__gc = function () where = inside and "inside" or "after" end})
    local t = {}
    inside = true
    for i = 1, 400000 do t[i] = i; f() end
    inside = false
    collectgarbage()
    print(name, "finalized", where)
  end
  for round = 1, 3 do
    loop("gc.long", function () local s = concat(parts) return s end)
    loop("gc.short", function () local s = lower(up) return s end)
  end
end

-- write barriers: an old (black) table gets its only reference to a new
-- object with a finalizer; a young collection must not find it dead
do
  collectgarbage("generational")
  local log = {}
  local function new (what)
    return setmetatable({}, {__gc = function () log[#log + 1] = what end})
  end
  local function old (t) collectgarbage(); collectgarbage() return t end
  local function young () for i = 1, 3 do collectgarbage("step") end end
  local function ins (t, v) insert(t, v) end
  local function insfirst (t, v) insert(t, 1, v) end
  local function setmt (t, v) setmetatable(t, v) end
  for i = 1, 5 do
    local t = old({nil, nil, nil, nil})
    ins(t, new("insert")); young(); log[#log + 1] = type(t[1])
    t = old({1, 2, nil, nil})
    insfirst(t, new("insert 1")); young(); log[#log + 1] = type(t[1])
    t = old({})
    setmt(t, new("metatable")); young(); log[#log + 1] = type(getmetatable(t))
    setmt(t, nil); t = nil; collectgarbage(); collectgarbage()
    log[#log + 1] = "|"
  end
  print("barrier", concat(log, " "))
  collectgarbage("incremental")
end

-- setmetatable marks an object for finalization
do
  local n = 0
  local mt = {__gc = function () n = n + 1 end}
  for i = 1, 100 do local t = setmetatable({}, mt) end
  collectgarbage()
  print("finalizers", n)
end
