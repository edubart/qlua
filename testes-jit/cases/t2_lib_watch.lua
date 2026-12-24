-- Library functions and operators of classes are looked up again only when a
-- table that leads to them has changed ('WATCHED', ljit.h; BK_LIB, ljit_s_tm.c;
-- tr_mtleads0, ljit_s_t2.c; points t2.lib.env, seen, name; t2.class.seen)
local floor, ceil, setmt = math.floor, math.ceil, setmetatable

-- of the function that runs, and of an inlined one; one lookup, and two.  The
-- global or the field gets another value by a store of its own ('SETS')
local SRC = [[
local _ENV = ...
local n = 0
local function leaf (x) return math.floor(x) end
local function new (x) return setmetatable({x = x}, mt) end
local function run (m)
  local s = 0
  for i = 1, m do
    s = s + math.floor(i + 0.5) + leaf(i + 0.25)
    local o = setmetatable({x = i}, mt)
    s = s + #new(i) + #o
  end
  return s
end
local function field (f) for i = 1, 3 do math.floor = f end end
local G = _ENV
local function lib (t) for i = 1, 3 do G.math = t end end
local function glob (f) for i = 1, 3 do setmetatable = f end end
local function env (e) _ENV = e end
return run, field, lib, glob, env]]

local function environment (f)
  return {math = {floor = f, ceil = ceil, x = 1}, setmetatable = setmt,
          mt = {__len = function (o) return o.x end, x = 1}, x = 1}
end

local E = environment(floor)
local run, field, lib, glob, env = load(SRC, "=s")(E)
local out = {}
local function show (what)
  local a = run(20)
  out[#out + 1] = what .. " " .. a .. " " .. run(20)
end
for _ = 1, 60 do run(20) end
for _ = 1, 60 do lib(E.math); field(floor); glob(setmt) end
show "first"
for round = 1, 3 do
  field(ceil); show "field"
  field(floor); show "field back"
  local m = E.math
  lib({floor = ceil, ceil = ceil, x = 1}); show "library"
  lib(m); show "library back"
  glob(function (t) return setmt(t, {__len = function () return 7 end}) end)
  show "global"
  glob(setmt); show "global back"
  rawset(E.math, "floor", ceil); show "rawset"
  rawset(E.math, "floor", floor); show "rawset back"
  env(environment(ceil)); show "environment"
  env(E); show "environment back"
  E.mt.__len = function () return 5 end; show "operator"
  E.mt.__len = function (o) return o.x end; show "operator back"
  m.floor = nil; m.floor = ceil; show "removed"
  for i = 1, 40 do m["k" .. i] = i end; m.floor = floor; show "grown"
  for i = 1, 40 do m["k" .. i] = nil end
end
-- a program that changes them all the time (LIB_CHANGES)
local s = 0
for i = 1, 700 do
  field(i % 2 == 0 and floor or ceil); s = s + run(3)
end
print(s)
for _, l in ipairs(out) do print(l) end
