-- library functions compiled in place in loops: table.unpack, string.byte with
-- several results, next, rawget, getmetatable, math.fmod, math.random, table.move,
-- tostring, math.type, and methods of files (ljit_s_intr.c, ljit_r_lib.c)
local E = setmetatable({}, {__index = _G})
local unpack, byte = table.unpack, string.byte
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do
    local v = t[i]
    t[i] = type(v) == "number" and string.format(math.type(v) == "float" and "%.14g" or "%d", v)
           or type(v) == "table" and "table" or tostring(v):gsub("0x%x+", "@"):gsub("^[^ ]*:%d+: ", "")
  end
  return table.concat(t, ",")
end
-- 'body' runs 90 turns with the usual arguments, then once with each other set
local function try(body, usual, others)
  local f = assert(load("local A, H = ... local p, q, r, n = 0 for i = 1, #A do local a, b, c, d, e = " ..
    "A[i][1], A[i][2], A[i][3], A[i][4], A[i][5] " .. body ..
    " if i > H then return p, q, r, n end end", "=x", "t", E))
  for k = 1, #others do
    local A = {}
    for i = 1, 90 do A[i] = usual[i % #usual + 1] end
    A[91] = others[k]
    for _ = 1, 3 do f(A, 89) end
    local s = show(select(2, pcall(f, A, 90)))
    io.write(s, " ")
  end
  print()
end
local mt = setmetatable({5, 6}, {__index = function(_, k) return k * 10 end, __len = function() return 4 end})
local hole, big = {1, nil, 3, nil}, {}
for i = 1, 230 do big[i] = i end
local hash = {[2] = "h", x = 1}
local T, S = {{7, 8, 9}, {1.5, "x", true}, {4, 5, 6}}, {{"alpha", 1, 2}, {"hello world", 3, 4}}
local tabs = {{T[1]}, {T[2]}, {T[3]}}

print("unpack")
try("p, q, r = table.unpack(a)", tabs, {{{}}, {{1}}, {{1, 2, 3, 4}}, {hole}, {mt}, {hash}, {big}, {5}, {}, {{nil, 2}}})
try("p, q = table.unpack(a)", tabs, {{{}}, {{1}}, {mt}, {"x"}, {hash}})
try("p, q, r = table.unpack(a, b, c)", {{T[1], 1, 3}, {T[2], 2, 3}},
  {{T[1], 3, 1}, {T[1], 2, 3}, {T[1], 0, 2}, {T[1], 2, 5}, {T[1], -1, 1}, {big, 1, 230}, {big, 20, 30}, {T[1], nil, nil},
   {T[1], 2}, {T[1], 1.0, 2.0}, {T[1], "1", 2}, {T[1], 1.5, 2}, {T[1], math.mininteger, math.maxinteger}, {mt, 1, 3},
   {T[1], math.maxinteger, math.maxinteger}, {hole, 1, 4}, {7, 1, 2}})
try("p, q, r = table.unpack(a, b)", {{T[1], 1}, {T[2], 2}, {T[3], 1}}, {{{1, 2, 3}, 2}, {{1, 2}, 3}, {{1, 2}, 0}, {{}, 1}, {{1, 2}, "1"}, {mt, 1}, {hash, 1}})
try("p = select('#', table.unpack(a))", tabs, {{{}}, {big}, {mt}, {hash}, {hole}})
try("local t = {table.unpack(a)} p, q = #t, t[1]", tabs, {{{}}, {big}, {mt}})
try("table.unpack(a) p = i", tabs, {{{}}, {big}, {mt}, {false}})

print("byte")
try("p, q = a:byte(b, c)", S, {{"abc", 2, 3}, {"abc", 3, 9}, {"abc", 0, 1}, {"abc", -2, -1}, {"abc", -9, 1}, {"abc", 2, 1},
  {"", 1, 2}, {"abc", 4, 5}, {"abc", 1.0, 2}, {"abc", "1", 2}, {"abc", 1.5, 2}, {"abc", 1}, {("x"):rep(300), 1, 300},
  {("y"):rep(300), 299, 300}, {"abc", 2, math.maxinteger}, {"abc", math.mininteger, 2}, {12, 1, 2}, {{}, 1, 2}})
try("p, q, r = string.byte(a, b, c)", S, {{"abc", 1, 3}, {"abc", 3, 3}, {65, 1, 2}, {nil, 1, 2}, {"abc", {}, 2}})
try("p, q = a:byte(b)", S, {{"abc", 2}, {"abc", -1}, {"abc", 0}, {"abc", 4}, {"", 1}, {"abc", "2"}, {65, 1}})
try("p = select('#', a:byte(b))", S, {{"abc", 1}, {"abc", 9}, {"abc", -9}})
try("p = select('#', a:byte(b, c))", S, {{"abc", 1, 3}, {("x"):rep(300), 1, 250}, {"", 1, 1}})
try("local t = {string.byte(a, 1, -1)} p, q = #t, t[#t]", S, {{"abc"}, {""}, {("x"):rep(300)}})

print("next, rawget, getmetatable")
try("p, q = next(a)", {{{x = 1}}, {{y = 2}}, {{3, 4}}}, {{{}}, {{nil, 2}}, {{false}}, {{[1.5] = 2}}, {{[big] = 1}}, {3}, {},
  {{nil, nil, z = 3}}, {mt}})
try("p = next(a) == nil", {{{x = 1}}, {{}}}, {{{}}, {{1}}, {"x"}})
do local t = {a = 1, b = 2, c = 3}; t.a = nil; t.b = nil; try("p, q = next(a)", {{{x = 1}}}, {{t}})
   t.c = nil; try("p, q = next(a)", {{{x = 1}}}, {{t}}) end
try("p = rawget(a, b)", {{T[1], 1}, {T[2], 2}, {hash, "x"}}, {{T[1], 0}, {T[1], 4}, {T[1], -1}, {T[1], 2.0}, {T[1], 1.5}, {hash, 2},
  {hash, "y"}, {hash, nil}, {hole, 2}, {mt, 1}, {mt, 3}, {{}, "x"}, {("x"):rep(50), 1}, {T[1], math.maxinteger + 1}, {T[1], 1 << 32 | 1}})
local M, P = {}, {__metatable = "mine"}
try("p = getmetatable(a) == b", {{setmetatable({}, M), M}, {setmetatable({}, M), P}}, {{setmetatable({}, P), "mine"}, {setmetatable({}, P), P},
  {{}, nil}, {1, nil}, {"x", getmetatable("")}, {io.stdout, getmetatable(io.stdout)}, {nil, nil}, {print, nil}})
do local W = {a1 = 1, a2 = 2, a3 = 3, a4 = 4, a5 = 5, a6 = 6, __metatable = false}
   try("p = getmetatable(a)", {{setmetatable({}, M)}}, {{setmetatable({}, W)}}) end

print("fmod")
local inf, nan = math.huge, 0/0
try("p = math.fmod(a, b) q = p == p", {{7.5, 2.0}, {10, 0.3}, {1e15, 7.1}}, {{-7.5, 2}, {7.5, -2}, {0.0, 3.5}, {-0.0, 3.5}, {inf, 2.5}, {5.5, inf},
  {1e300, 3.3}, {5e-324, 1.5}, {1.5, 5e-324}, {7.5, 0.0}, {7, 3}, {7, 0}, {7, -1}, {7, 2.5}, {-7, 2.5}, {7.5, 3}, {"7", 2.5}, {{}, 1}, {0.3, 0.1},
  {1e17, 3.0}, {4.0, 2.0}, {1.9999999999999998, 2.0}, {math.maxinteger, 2.5}})
do -- against the C function itself, by a call that is not compiled in place
  local fmod, x, bad = math.fmod, 1, 0
  local slow = coroutine.wrap(function(a, b) while true do a, b = coroutine.yield((select(2, pcall(fmod, a, b)))) end end)
  for i = 1, 3000 do
    x = (x * 16807) % 2147483647
    local a, b = x / ((i % 13) ^ 9 + 1), (x % 1009 + 1) / 2 ^ (i % 40)
    if fmod(a, b) ~= slow(a, b) then bad = bad + 1 end
  end
  print(bad)
end

print("random")
math.randomseed(42)
try("p = math.random(a, b)", {{1, 6}, {-5, 5}}, {{3, 3}, {1, 0}, {1.0, 6}, {"1", 3}, {math.mininteger, math.maxinteger}, {0.5, 2}, {1, 2, 3}})
try("p = math.random(a)", {{6}, {100}}, {{1}, {0}, {-1}, {2.0}, {"x"}})
try("p = math.random() q = p < 1", {{}, {}}, {{}, {}})

print("move")
local function mv(...) return table.concat((table.move(...)), " ") end
local function seq(n) local t = {} for i = 1, n do t[i] = i end return t end
try("p = table.concat(table.move(a, b, c, d), ' ')", {{seq(8), 2, 5, 1}, {seq(8), 1, 4, 5}}, {{seq(8), 1, 7, 2}, {seq(8), 2, 8, 1}, {seq(4), 1, 4, 3},
  {seq(4), 3, 2, 1}, {seq(4), 1, 2, 1.0}, {seq(4), 0, 1, 2}, {seq(4), 1, 4, 4}, {mt, 1, 2, 1}, {seq(4), 1, 2, "x"}, {4, 1, 2, 3},
  {seq(4), math.mininteger, math.maxinteger, 1}, {seq(4), 1, 2, math.maxinteger}, {seq(4), 2, 3, 0}, {seq(4), 5e-324, 2, 1}})
try("p = table.concat(table.move(a, b, c, d, e, 1), ' ')", {{seq(8), 2, 5, 1, seq(9)}}, {{seq(4), 1, 2, 3, seq(5)}})
try("p = table.concat(table.move(a, b, c, d, e), ' ') q = p == table.concat(e, ' ')", {{seq(8), 2, 5, 1, seq(9)}, {seq(8), 1, 4, 5, seq(8)}},
  {{seq(8), 1, 8, 1, {}}, {seq(3), 1, 3, 2, seq(5)}, {seq(3), 1, 3, 1, nil}, {seq(3), 1, 3, 1, 7}, {seq(3), 1, 2, 1, mt}, {{1, 2, nil, 4}, 1, 2, 3, seq(4)}})
do -- an old table gets the only references to new objects
  collectgarbage("generational")
  local dead = 0
  local function new() return setmetatable({}, {__gc = function() dead = dead + 1 end}) end
  local function move(from, to) for i = 1, 2 do table.move(from, i, i + 1, i, to) end end
  local function fill(t) move({new(), new(), new()}, t) end
  local none, t = {false, false, false}, {false, false, false}
  for i = 1, 60 do move(none, t) end
  for k = 1, 3 do
    collectgarbage(); collectgarbage()
    fill(t)
    for i = 1, 3 do collectgarbage("step") end
    print(dead, type(t[1]), type(t[3]))
    move(none, t)
  end
  collectgarbage("incremental")
end

print("tostring, math.type")
try("p = tostring(a) .. '.'", {{true}, {false}, {12}, {"s"}}, {{nil}, {1.5}, {print and "z"}, {false}, {setmetatable({}, {__tostring = function() return "T" end})}})
debug.setmetatable(true, {__tostring = function(b) return b and "yes" or "no" end})
try("p = tostring(a)", {{true}, {false}}, {{true}, {false}})
debug.setmetatable(true, nil)
local kinds = {{1}, {2.5}, {3}, {4.5}}
for _, k in ipairs {"integer", "float", "number", "x"} do
  try("if math.type(a) == '" .. k .. "' then p = p + 1 else p = p + 100 end", kinds, {{1}, {1.5}, {"1"}, {nil}, {{}}, {print}})
  try("if math.type(a) ~= '" .. k .. "' then p = p + 1 end", kinds, {{1}, {1.5}, {"1"}})
end
try("local x = i * 0.5 if math.type(x) == 'float' then p = p + 1 end if math.type(i) == 'integer' then p = p + 2 end if math.type(i) == 'float' then p = p + 1000 end",
  kinds, {{1}})
try("local x = {} if math.type(x) == 'float' then p = p + 1 end if type(i) == 'number' then p = p + 2 end", kinds, {{1}})

print("methods of files")
do
  local f = io.tmpfile()
  local n = 0
  for i = 1, 200 do f:write(i, " "); if f:seek("cur") > 0 then n = n + 1 end end
  f:seek("set"); local s = f:read("a"); print(n, #s)
  local fmt = getmetatable(f)
  local idx = fmt.__index
  local function call(o, k) for i = 1, 100 do n = n + (o:seek("set") or 0) end return n end
  call(f); fmt.__index = function(_, k) return function() return 2 end end
  print(call(f)); fmt.__index = {seek = function() return 3 end}
  print(call(f)); fmt.__index = nil
  print(pcall(call, f)); fmt.__index = idx
  print(call(f)); f:close()
  print(pcall(call, f)); print(pcall(call, 5)); print(call({seek = function() return 1 end}))
  debug.setmetatable(io.stdout, nil); print(pcall(call, io.stdout) == false)
  debug.setmetatable(io.stdout, fmt)
end

print("functions replaced while the loop runs")
local function other(...) return "o", ... end
for _, w in ipairs {{"table", "unpack", "p, q = table.unpack(a, 1, 2)", {T[1], 1}}, {"_", "rawget", "p, q = rawget(a, 1)", {T[1], 1}},
    {"_", "next", "p, q = next(a)", {T[1], 1}}, {"math", "fmod", "p, q = math.fmod(7, 4)", {1}}, {"math", "random", "p, q = math.random(1, 1)", {1}},
    {"table", "move", "p, q = table.move(a, 1, 1, 1)", {T[1]}}, {"math", "type", "p = 0 if math.type(a) == 'integer' then p = 1 end", {1}},
    {"string", "byte", "p, q = string.byte('abc', 2, 3)", {1}}, {"_", "getmetatable", "p, q = getmetatable(a)", {M, 1}},
    {"_", "type", "p = type(a)", {{1, 2}}, rawlen},
    {"math", "random", "p = math.random(1, 1)", {1}, ("abc"):gmatch(".")}} do
  local lib = w[1] == "_" and E or _G[w[1]]
  local f = assert(load("local a, N, lib, name, new = ... local p, q for i = 1, N do " ..
    " if i == N - 3 then lib[name] = new end " .. w[3] .. " end return p, q", "=y", "t", E))
  local was = rawget(lib, w[2])
  f(w[4][1], 90, {}, 1); f(w[4][1], 90, {}, 1)
  local s = show(f(w[4][1], 90, lib, w[2], w[5] or other))
  lib[w[2]] = was
  print(w[2], s)
end
