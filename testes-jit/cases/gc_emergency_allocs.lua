-- Every allocation of compiled code (tables, closures, concatenation, growing
-- arrays and hash parts, library calls without a C frame) made to fail:
--  - once, so that an emergency collection runs in the middle of the
--    instruction and the allocation then works;
--  - for good after the first n, for each n: a memory error, after which the
--    memory is checked (T.checkmemory) and everything goes on.
-- (Numbers go through 'tostring': '..' makes no strings of them when compiled.)
-- Needs the test library (diff-ltests); without it the same code runs and
-- only its results are compared.
local T = rawget(_G, "T")
local failnext = T and T.allocfailnext or function() end
local alloccount = T and T.alloccount or function() end
local check = T and T.checkmemory or function() end

local weak = setmetatable({}, {__mode = "v"})
local cls = {}; cls.__index = cls
local up = {}
local ops = {
  newtable = function(i) failnext(); local t = {}; return t, 0 end,
  hash4 = function(i) failnext(); local t = {a = i, b = {i}, c = 3}; return t.b, 1 end,
  hash8 = function(i) failnext(); local t = {a = i, b = {i}, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, k = 9}; return t.b, 1 end,
  array = function(i) local x = {i}; failnext(); local t = {x, {i}, i, "s" .. tostring(i)}; return t[2], 1 end,
  both = function(i) local x = {i}; failnext(); local t = {x, 2, 3, a = 1, b = x}; return t.b, 1 end,
  closure = function(i) local v = {i}; failnext(); local f = function() return v end; v = {i, v}; return f(), 2 end,
  concat = function(i) failnext(); local s = "x" .. tostring(i) .. "abcdefghijklmnopqrstuvwxyz0123456789" .. tostring(i); return {#s}, 1 end,
  append = function(i) local t = {}; for j = 1, 9 do failnext(); t[j] = {i} end return t[9], 1 end,
  append1 = function(i) local t = {}; for j = 1, 9 do failnext(); t[#t + 1] = {j} end return t, 9 end,
  insert = function(i) local t = {}; for j = 1, 9 do failnext(); table.insert(t, {j}) end return t, 9 end,
  newkey = function(i) local t = {}; for j = 1, 9 do failnext(); t["k" .. tostring(j)] = {i} end return t.k9, 1 end,
  intkey = function(i) local t = {}; for j = 1, 9 do failnext(); t[j * 100] = {i} end return t[900], 1 end,
  setlist = function(i) local a, b = {i}, {i, i}; failnext(); local t = {a, b, table.unpack(a)}; return t[2], 2 end,
  vararg = function(i) return (function(...) failnext(); local t = {...}; return t end)({i}, {i}, i), 3 end,
  setmt = function(i) failnext(); local t = setmetatable({i}, cls); return t, 1 end,
  fin = function(i) local g = setmetatable({i}, {__gc = function(o) up[1] = o end}); failnext(); g = {i}; return g, 1 end,
  sub = function(i) local s = "abcdefgh" .. tostring(i); failnext(); local r = s:sub(2, 5 + i % 3); return {r}, 1 end,
  fmt = function(i) failnext(); return {string.format("%s=%05d", "k", i)}, 1 end,
  tconcat = function(i) local t = {"a", "b" .. tostring(i)}; failnext(); return {table.concat(t, ",")}, 1 end,
  upper = function(i) failnext(); return {("abc" .. tostring(i)):upper()}, 1 end,
  coro = function(i) local x = {i}; failnext(); local c = coroutine.wrap(function() local y = x; coroutine.yield(y); return x end); c(); failnext(); return c(), 1 end,
  setup = function(i) local v = {}; local f = function(x) v = x; return v end; failnext(); up[2] = f({i}); return f({i}), 1 end,
}
local names = {}; for k in pairs(ops) do names[#names + 1] = k end; table.sort(names)

local function run(f, n)
  local s = 0
  for i = 1, n do
    local t, len = f(i)
    weak[1] = t; weak[2] = {}
    s = s + #t - len
    if #t ~= len then return "BAD" end
  end
  return s
end

local uneven = {array = true, intkey = true, append = true, fin = true, insert = true, append1 = true,
                newkey = true}
for _, mode in ipairs{"incremental", "generational"} do
  collectgarbage(mode)
  for _, name in ipairs(names) do
    local f = ops[name]
    print(mode, name, run(f, 80))
    check()
    -- memory errors: after n allocations none works
    failnext = function() end
    local n, ok, r = 0
    repeat
      collectgarbage(); collectgarbage("stop")
      alloccount(n)
      ok, r = pcall(run, f, 2)
      alloccount()
      collectgarbage("restart")
      check()
      n = n + 1
    until ok or n > 300 or not T
    if not T then ok, r = pcall(run, f, 2) end
    -- (a region need not create the table of 'array': fewer allocations; and it may
    -- make the new item twice, when the store finds no room and leaves: more)
    print(mode, name, ok, r, T and not uneven[name] and n)
    failnext = T and T.allocfailnext or failnext
  end
end
