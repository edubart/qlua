-- Programs that showed bugs of earlier versions of Lua (5.1 to 5.4, from the
-- public list at lua.org/bugs.html, rewritten): places where an interpreter,
-- and so a compiler, goes wrong easily.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
-- unary minus and constants; -0.0 and 0.0 are different constants
case("zeros", function() local a, b = 0.0, -0.0; return 1 / a, 1 / b, 1 / -0.0, 1 / (0.0 * -1), 1 / -(0) == 1 / 0 end)
-- comparisons that are chained with 'and', 'or' and negated
case("jumps", function(i) local function f(a, b) return (a and b) == false, not (a or b), (a == b) ~= true, not not (a and b) end return f(nil, false), f(1, 1) end)
-- a table that grows inside its own constructor or a multiple assignment
case("assign", function() local a = {1}; a[1], a[a[1]], a[2] = 10, 20, a[1]; local i, t = 1, {}; i, t[i] = 2, 5; return a[1], a[2], i, t[1], t[2] end)
-- 'break' out of a loop with upvalues and to-be-closed variables; 'repeat' with a local in its condition
case("repeatup", function() local fs, n = {}, 0 repeat local x = n; fs[#fs + 1] = function() x = x + 1 return x end; n = n + 1; if n == 5 then break end until x > 10 return fs[1](), fs[1](), fs[5]() end)
-- string.format('%s') with a long string, string.rep with huge counts, gsub with anchors, find past the end
case("lib", function() return ("%s"):format(("a"):rep(2000)) == ("a"):rep(2000), ("aaa"):gsub("^a", "b"), ("abc"):find("", 10), ("abc"):find("", 4), ("a\0a"):find("a", 2), ("x"):rep(0, ("y"):rep(100)), ("%d"):format("10") end)
-- sort with a comparison function that fails; concat, unpack and move at the limits of the integers
case("limits", function() return pcall(table.concat, {}, "x", math.maxinteger, math.maxinteger - 1), pcall(table.unpack, {}, math.maxinteger, math.maxinteger), pcall(string.rep, "", math.maxinteger), select(2, pcall(table.concat, {1}, "", 1, math.maxinteger)) end)
-- 'pairs' during assignments to existing fields, and dead keys
case("deadkeys", function() local t = {} for k = 1, 100 do t["k" .. k] = k end local n = 0 for k, v in pairs(t) do t[k] = nil; if v % 10 == 0 then collectgarbage "step" end n = n + 1 end return n, next(t) end)
-- error in an error handler; error objects nil; stack overflow in a handler
case("handlers", function() return xpcall(error, function(e) return e .. "!" end, "a", 0), select("#", pcall(error)), (xpcall(function() local x = nil; x() end, function() local y = nil; y() end)), (pcall(string.gsub, "a", "a", error)) end)
-- negation of the smallest integer, integer division and modulo at the limits
case("minint", function(i) local m, one = math.mininteger, -1 return -m == m, m // one, m % one, m // -1, m % -1, math.abs(m), -m // 1, m * -1, pcall(function() return m // (i - i) end) end)
-- float loops that stop, loops with an accumulated error, huge steps
case("loops", function() local n = 0 for i = math.maxinteger - 1, math.huge do n = n + 1 end for i = 1, 2, 1e308 do n = n + 10 end for i = 0.1, 0.35, 0.1 do n = n + 100 end return n end)
-- coroutine.close of a coroutine with pending closes, wrap in a dead state, yield in __close after an error
case("coclose", function() local s = "" local co = coroutine.wrap(function() local x <close> = setmetatable({}, {__close = function(_, e) s = s .. tostring(e); coroutine.yield "in close" end}); error("E", 0) end) local a = co(); local ok, e = pcall(co) return s, a, ok, e, pcall(co) end)
-- upvalues shared between a coroutine and its creator, while the stack grows
case("stackgrow", function(i) local x = 1 local function inc() x = x + 1 end local function deep(n) if n == 0 then inc() return x end local a, b, c = n, n, n; return deep(n - 1) + (a - b) * c end local r = deep(150 + i); return r, x end)
-- the number of results of a tail call to a C function, and of a method on a string
case("tailc", function() local function f(...) return select(2, ...) end local function g(s) return s:find "b" end return f(1, 2, 3), g "abc", (g "abc") end)
-- 'goto' into the end of a block, a label at the end of a function with return values pending
case("labels", function(i) do goto e; local a; ::e:: end for k = 1, 3 do local x = k; if x == 2 then goto cont end; i = i + x ::cont:: end return i > 0 end)
-- __newindex and __index on the metatable of the global table; _ENV changed in a loop
case("env", function(i) local r = {} for k = 1, 3 do local _ENV = {x = k, r = r}; r[k] = x; x = nil; r[k + 3] = x == nil end return r[1], r[2], r[3], r[4] end)
-- a vararg function called through pcall, as a method, as a metamethod, and as the main chunk of a loaded string
case("varargs", function() local t = setmetatable({}, {__index = function(...) return select("#", ...) end, __call = function(...) return select("#", ...) end}) return t.x, t(1, nil), t.y end)
case("vararg2", function() return load "local a, b = ...; return b, a, select('#', ...)"(1, nil, 3) end)
-- tostring of integers as floats and back, string keys that are numbers, long keys
case("conv", function() local t = {["1"] = "s", [1] = "i"} return t["1"], t[1], t[1.0], t["1.0"], 2 ^ 53 == 2 ^ 53 + 1, 9007199254740993 == 2 ^ 53, 9007199254740993 < 2 ^ 53 + 2, "10" + 0 == 10, 10 == "10" end)
-- 'lua_settop' with to-be-closed variables; a for loop closed by an error in its iterator
case("forclose", function() local log = {} local c = setmetatable({}, {__close = function(_, e) log[#log + 1] = tostring(e) end}) pcall(function() for x in function(_, k) if k then error("iter", 0) end return 1 end, nil, nil, c do end end) for x in function(_, k) return not k or nil end, nil, nil, c do end return table.unpack(log) end)
-- string to number conversions with many digits, exponents that cancel
p(tonumber("0." .. ("0"):rep(400) .. "1e401"), tonumber("1" .. ("0"):rep(400) .. "e-400"), tonumber("0x" .. ("f"):rep(20)), tonumber("0x1" .. ("0"):rep(300) .. "p-1200"), 0x.1p4, 1e-310 > 0, tonumber "1e")
-- a chunk with many nested functions and blocks that is dumped; loading it with a wrong mode
do local s = "return 1" for k = 1, 40 do s = "local a" .. k .. " = " .. k .. " return (function() " .. s .. " + a" .. k .. " end)()" end local f = load(s); p(f(), load(string.dump(f))(), load(string.dump(f), "", "t")) end
-- debug.sethook in a coroutine that ends, getinfo of a dead one, getlocal of a C function
do local co = coroutine.create(function() local a = 1 end); debug.sethook(co, function() end, "l"); coroutine.resume(co); p(debug.getinfo(co, 0), pcall(debug.getlocal, co, 0, 1)); p(debug.getinfo(1, "u").nups, debug.getlocal(1, 1)) end
