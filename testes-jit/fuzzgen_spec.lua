-- testes-jit/fuzzgen_spec.lua SEED [NSTMTS] > prog.lua
-- Programs designed to break speculation (tier S, ljit_r_spec.c) and the
-- tier-1/tier-2 guards: object-oriented and numeric code whose types,
-- table shapes and metatables change on RARE iterations, so that code
-- specialized on the common case meets every other case at some point.
--   - classes with methods and inheritance through __index tables;
--     objects of the same and of different field layouts at one site;
--   - fields changing type (int/float/string/nil/table) on rare
--     iterations; two names aliasing one table, store through one and
--     load through the other;
--   - keys added until rehash, set to nil and re-added; tables swapped for
--     others of a different size;
--   - setmetatable and __index/__newindex/__eq/__lt/__le/__concat/__len/
--     __add/__unm appearing mid-loop;
--   - integer/float mixes with NaN, -0.0, inf, minint, overflow;
--   - polymorphic receivers switching every N iterations;
--   - closures capturing and mutating loop locals;
--   - pcall/error inside methods, coroutines yielding inside methods,
--     debug.sethook installed and removed mid-run.
-- EVERY intermediate value goes into the output: each iteration prints
-- one line with all values folded on it ('F'), and every 16 iterations
-- (and at the end) a dump of every object's fields.  Deterministic per
-- seed, no pairs()/addresses/hash-order dependence.
-- Run: testes-jit/fuzz.sh --gen spec --stock --seeds 1..2000
-- (check.sh runs it in modes off def thr0 exit spec0 specs1 specs7 specx).
--
-- EXTENSION POINT (tier-S authors): add a statement kind with
--   feature("name", weight, function(G) return "<lua statement>" end)
-- below.  G gives: G.obj() an object expression (o1..o4, aliases, R[k]),
-- G.field() a field name, G.val() a value expression of any type,
-- G.num() a number expression (NaN, -0.0, inf, minint, ...), G.rare(s)
-- wraps statement 's' to run only on rare iterations, G.R/G.pick the
-- random source (use only these: determinism).  Fold every result with
-- F(...) (several values allowed); P(f, ...) runs f under pcall and
-- folds the outcome.  'i' is the iteration number inside the body.
-- FUZZSPEC_ONLY=name1,name2 restricts the features (to reduce a failure).
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local NST = tonumber(arg[2]) or 40
local R = math.random
local function pick(t) return t[R(#t)] end

local FIELDS = {"x", "y", "z", "a", "n"}
local OBJS = {"o1", "o2", "o3", "o4", "al", "RV[1]", "RV[2]", "cur"}
local NUMS = {"0", "1", "-1", "3", "7", "2^53", "math.maxinteger", "math.mininteger",
  "0.5", "-0.0", "0.0", "1/0", "-1/0", "0/0", "7.25", "-2.5", "1e308", "i", "-i", "i*0.5",
  "i//3", "(i%7)-3", "'10'", "'0x10'", "3.0"}
local VALS = {"i", "i*1.5", "-i", "'s'..i", "nil", "true", "false", "{id='n'..i}", "o1", "1/0",
  "0/0", "-0.0", "math.mininteger", "math.maxinteger", "2^31", "i%3 == 0 and i or i+0.5"}
local MTS = {"MT_IDX_T", "MT_IDX_F", "MT_NEWIDX", "MT_ARITH", "MT_CMP", "nil", "Base", "Der", "Oth"}

local G = { R = R, pick = pick }
function G.obj() return pick(OBJS) end
function G.field() return pick(FIELDS) end
function G.val() return pick(VALS) end
function G.num() return pick(NUMS) end
function G.rare(s)
  local p = pick({7, 13, 29, 50, 97})
  return ("if i %% %d == %d then %s end"):format(p, R(p) - 1, s)
end

local FEATURES = {}
local function feature(name, weight, gen)
  FEATURES[#FEATURES + 1] = { name = name, weight = weight, gen = gen }
end

-- field loads and stores; types changing on rare iterations
feature("getfield", 6, function(G) return ("F(%s.%s)"):format(G.obj(), G.field()) end)
feature("setfield", 4, function(G)
  return ("%s.%s = %s"):format(G.obj(), G.field(), pick({"i", "i*0.5", "i+1", G.num()})) end)
feature("settype", 3, function(G)
  return G.rare(("%s.%s = %s"):format(G.obj(), G.field(), G.val())) end)
feature("fieldarith", 4, function(G)
  return ("P(function() local o = %s; o.%s = o.%s %s %s; return o.%s end)"):format(
    G.obj(), "x", G.field(), pick({"+", "-", "*", "/", "//", "%", "^"}), G.num(), "x") end)
-- aliasing: store through one name, load through the other
feature("alias", 3, function(G)
  local f = G.field()
  return ("al = %s; al.%s = %s; F(%s.%s, al.%s)"):format(G.obj(), f, G.val(), pick({"o1", "o2", "o3"}), f, f) end)
feature("aliasnil", 2, function(G)
  local f = G.field()
  return ("do local b = %s; local c = b; c.%s = nil; F(b.%s); c.%s = %s; F(b.%s) end"):format(
    G.obj(), f, f, f, G.val(), f) end)
-- shape changes: rehash by new keys, delete and re-add, swaps
feature("rehash", 2, function(G)
  return G.rare(("for j = 1, %d do %s['k'..j] = j end"):format(R(40), G.obj())) end)
feature("unhash", 2, function(G)
  return G.rare(("for j = 1, %d do %s['k'..j] = nil end"):format(R(40), G.obj())) end)
feature("shrink", 1, function(G)
  return G.rare(("do local t = %s; for j = 1, 40 do t['k'..j] = nil end; t.x = nil; t.y = nil; "
    .. "collectgarbage(); t.q = 1; t.q = nil; t.x = i end"):format(G.obj())) end)
feature("swap", 2, function(G)
  return G.rare(("%s = %s"):format(pick({"o1", "o2", "o3", "o4", "cur"}),
    pick({"mk(i)", "mk2(i)", "{}", "{x=i}", "{a=1,b=2,c=3,d=4,e=5,f=6,g=7,h=8,x=i,y=1}", "o1", "o2", "Der.new(i, 2)"}))) end)
feature("array", 2, function(G)
  return ("do local t = %s; t[%s] = %s; F(t[%s], t[1], t[2]) end"):format(
    G.obj(), pick({"1", "2", "3", "i%4+1", "0", "-1", "1.0", "2^53"}), G.val(), pick({"1", "2", "i%4+1", "3"})) end)
-- metatables appearing mid-loop
feature("setmt", 2, function(G)
  return G.rare(("setmetatable(%s, %s)"):format(pick({"o1", "o2", "o3", "o4", "cur"}), pick(MTS))) end)
feature("mtfield", 2, function(G)
  return G.rare(("%s.%s = %s"):format(pick({"Base", "Der", "MT_IDX_T", "Oth"}),
    pick({"__index", "__newindex", "sum", "get", "x", "__eq", "__lt", "__len"}),
    pick({"nil", "Base", "Oth", "function(t, k) return k end", "function(a, b) return true end", "IDXT", "i"}))) end)
feature("mmops", 3, function(G)
  local a, b = G.obj(), G.obj()
  return ("P(function() return %s end)"):format(pick({
    a .. " == " .. b, a .. " < " .. b, a .. " <= " .. b, a .. " .. 'c'", "LEN(" .. a .. ")",
    a .. " + 1", "-" .. a, a .. " ~= " .. b})) end)
-- methods, inheritance and polymorphic receivers
feature("method", 5, function(G)
  return ("P(function() return %s:%s(%s) end)"):format(G.obj(),
    pick({"sum", "get", "scale", "boom", "co", "kind"}), pick({"'x'", "2", "i", "'y'", "0.5"})) end)
feature("poly", 4, function(G)
  return ("do local r = RV[(i // %d) %% #RV + 1]; P(r.sum, r); F(r.x) end"):format(pick({1, 2, 3, 7, 16})) end)
feature("polyrot", 1, function(G)
  return G.rare("RV[#RV + 1] = table.remove(RV, 1)") end)
-- numbers
feature("arith", 6, function(G)
  return ("P(function() local a, b = %s, %s; return a %s b end)"):format(G.num(), G.num(),
    pick({"+", "-", "*", "/", "//", "%", "^", "<", "<=", "==", "~=", ">", "&", "|", "<<", ">>"})) end)
feature("numloop", 3, function(G)
  return ("do local s = %s; for k = %s, %s, %s do s = s %s k; if k > 50 then break end end; F(s) end"):format(
    pick({"0", "0.0", "-0.0", "i"}), pick({"1", "0.5", "i%5", "-3"}), pick({"5", "4.5", "i%9", "1/0"}),
    pick({"1", "2", "0.5", "-1"}), pick({"+", "-", "*"})) end)
feature("numvar", 3, function(G)
  return ("do local v = (i %% %d == 0) and %s or %s; F(v + 1, v * 2, v < 3, v == v, -v) end"):format(
    pick({3, 7, 31}), G.num(), pick({"i", "i*0.25"})) end)
feature("intovf", 1, function(G)
  return ("F(math.maxinteger + %s, math.mininteger - %s, math.mininteger // %s, math.mininteger %% %s)"):format(
    pick({"1", "i", "1.0"}), pick({"1", "i%2"}), pick({"-1", "1", "2"}), pick({"-1", "3", "-3"})) end)
-- closures over loop locals
feature("closure", 2, function(G)
  return ("do local c = %s; local f = function(d) c = c + d; return c end; F(f(1), f(i), c); cl = f end"):format(
    pick({"i", "0.5", "-0.0", "math.maxinteger"})) end)
feature("upval", 2, function(G)
  return "if cl then P(cl, 1) end; up = up + 1; F(up)" end)
-- errors, coroutines, hooks
feature("error", 2, function(G)
  return ("P(function() local o = %s; if o.%s == nil then error({code = i}) end; return o.%s .. '' end)"):format(
    G.obj(), G.field(), G.field()) end)
feature("coro", 2, function(G)
  return ("do local co = coroutine.wrap(function(o) for k = 1, 3 do coroutine.yield(o:sum()) end; return 'done' end); "
    .. "P(co, %s); P(co); P(co); P(co) end"):format(G.obj()) end)
feature("hook", 1, function(G)
  return G.rare(pick({"debug.sethook(function() HC = HC + 1 end, '', 100)", "debug.sethook()",
    "debug.sethook(function(e, l) HL = HL + 1 end, 'l')"})) end)
feature("gc", 1, function(G)
  return G.rare(pick({"collectgarbage()", "collectgarbage('step', 0)"})) end)

-- restriction for reducing a failure
do
  local only = os.getenv("FUZZSPEC_ONLY")
  if only and only ~= "" then
    local keep = {}
    for _, f in ipairs(FEATURES) do
      if ("," .. only .. ","):find("," .. f.name .. ",", 1, true) then keep[#keep + 1] = f end
    end
    FEATURES = keep
  end
end
local TOTALW = 0
for _, f in ipairs(FEATURES) do TOTALW = TOTALW + f.weight end
local function stmt()
  local r = R(TOTALW)
  for _, f in ipairs(FEATURES) do
    r = r - f.weight
    if r <= 0 then return f.gen(G) end
  end
end

local P_ = {}
local function w(s) P_[#P_ + 1] = s end
w("-- generated by fuzzgen_spec.lua seed " .. seed)
w(([[
local NIT = %d
local LINE, NV = {}, 0
local function canon(x)
  local tx = type(x)
  if tx == "number" then
    if x ~= x then return "nan" end
    if math.type(x) == "integer" then return tostring(x) end
    return string.format("%%.17g", x) .. (x == 0 and 1/x < 0 and "(-0)" or "")
  elseif tx == "table" then return "T" .. tostring(rawget(x, "id"))
  elseif tx == "string" then return string.format("%%q", x)
  elseif tx == "nil" or tx == "boolean" then return tostring(x)
  else return tx end
end
local function F(...)
  for k = 1, select("#", ...) do NV = NV + 1; LINE[#LINE + 1] = canon((select(k, ...))) end
end
-- '#' of a table with holes may give any border (which one depends on
-- the string hash seed, random per run): print only that it is a border
local function LEN(a)
  local n = #a
  local mt = getmetatable(a)
  if type(a) ~= "table" or math.type(n) ~= "integer" or
     (type(mt) == "table" and rawget(mt, "__len")) then return n end
  return n == 0 and rawget(a, 1) == nil or
         n > 0 and rawget(a, n) ~= nil and rawget(a, n + 1) == nil
end
local function errv(e)
  if type(e) == "string" then return (e:gsub("0x%%x+", "ADDR")) end
  if type(e) == "table" then return "E" .. tostring(rawget(e, "code")) end
  return canon(e)
end
local function P(f, ...)
  local r = table.pack(pcall(f, ...))
  if r[1] then F("ok", table.unpack(r, 2, r.n)) else F("err", errv(r[2])) end
end
local nid = 0
local function id(t) nid = nid + 1; t.id = nid; return t end
local Base = {}; Base.__index = Base
function Base.new(x, y) return setmetatable(id({x = x, y = y}), Base) end
function Base:sum() return self.x + self.y end
function Base:get(f) return self[f] end
function Base:scale(k) self.x = self.x * k; self.y = self.y * k; return self.x end
function Base:boom(f) if self[f] == nil then error("no field " .. tostring(f)) end; return self[f] end
function Base:co(k) local c = coroutine.wrap(function() coroutine.yield(self.x); return self.y end); return c(), c() end
function Base:kind() return "base" end
local Der = setmetatable({}, {__index = Base}); Der.__index = Der
function Der.new(x, y) local o = Base.new(x, y); o.z = x; return setmetatable(o, Der) end
function Der:sum() return Base.sum(self) * 2 + (self.z or 0) end
function Der:kind() return "der" end
local Oth = {}; Oth.__index = Oth
function Oth:sum() return (self.a or 0) - (self.x or 0) end
function Oth:get(f) return rawget(self, f) end
function Oth:kind() return "oth" end
local IDXT = {x = 100, y = 200, z = 300, a = 400, n = 500, sum = Base.sum}
local MT_IDX_T = {__index = IDXT}
local MT_IDX_F = {__index = function(t, k) return k == "x" and 7 or nil end}
local SHADOW = {}
local MT_NEWIDX = {__index = SHADOW, __newindex = function(t, k, v) SHADOW[k] = v end}
local MT_ARITH = {__add = function(a, b) return 42 end, __unm = function(a) return -1 end,
  __concat = function(a, b) return "cc" end, __len = function(a) return 3 end, __index = Base}
local MT_CMP = {__eq = function(a, b) return true end, __lt = function(a, b) return false end,
  __le = function(a, b) return true end, __index = Oth}
local function mk(i) return Base.new(i, i * 0.5) end
local function mk2(i) return setmetatable(id({y = i, x = -i, z = i // 2, a = 1}), Oth) end
local o1, o2, o3, o4 = Base.new(1, 2), Der.new(3, 4.5), mk2(5), id({x = 1, y = 2, n = 3})
local al, cur = o1, o2
local RV = {o1, o2, o3, Base.new(-1, 0.25), Der.new(2^53, 1)}
local cl, up, HC, HL = nil, 0, 0, 0
local function dump(i)
  local d = {}
  for _, o in ipairs({o1, o2, o3, o4, al, cur}) do
    for _, f in ipairs({"id", "x", "y", "z", "a", "n", "k1", "k40"}) do d[#d + 1] = canon(rawget(o, f)) end
    d[#d + 1] = canon(getmetatable(o) and "mt" or "nomt")
  end
  print("dump " .. i .. ": " .. table.concat(d, " "))
end
local function body(i)
]]):format(pick({60, 120, 200, 300})))
for _ = 1, NST do  -- half the statements under pcall: an error ends only them
  local s = stmt()
  if R(2) == 1 then w("  " .. s) else w("  P(function() " .. s .. " end)") end
end
w([[
end
for i = 1, NIT do
  local ok, e = pcall(body, i)
  if not ok then F("bodyerr", errv(e)) end
  print(i .. " [" .. NV .. "] " .. table.concat(LINE, " "))
  LINE = {}
  if i % 16 == 0 then dump(i) end
end
debug.sethook()
dump("end"); print("hooks", HC > 0, HL > 0, up)]])
print(table.concat(P_, "\n"))
