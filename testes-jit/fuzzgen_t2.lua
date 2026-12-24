-- fuzzgen_t2.lua: random programs aimed at tier 2 (register-cached numeric
-- loops), for fuzz.sh --gen t2.  usage: lua fuzzgen_t2.lua SEED > prog.lua
-- Each program defines a few functions whose innermost loop only holds
-- numeric operations, truthiness tests, array reads/writes and upvalue
-- reads (the region opcodes), then calls each of them many times with
-- arguments whose types change from call to call (int, float, nil, false,
-- strings, tables with holes or metamethods), changing the upvalues and
-- the tables between calls.  Every call is protected; results, error
-- messages and the final table contents are printed.  Loops are bounded.
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end

local numk = {"0", "1", "-1", "2", "3", "7", "-3", "0.5", "-2.5", "0.0", "-0.0",
  "1e308", "(1/0)", "(-1/0)", "(0/0)", "MX", "MN", "2^53", "(MX - 1)", "64", "-64", "100"}
local numki = {"0", "1", "-1", "2", "3", "7", "-3", "MX", "MN", "(MX - 1)", "64", "-64", "100", "63"}
local numkf = {"0.5", "-2.5", "0.0", "-0.0", "1e308", "(1/0)", "(-1/0)", "(0/0)", "2^53", "1.5", "3.0"}
local opsi = {"+", "-", "*", "+", "-", "*", "//", "%", "&", "|", "~", "<<", ">>"}
local opsf = {"+", "-", "*", "/", "+", "-", "*"}
-- flavor of the current function: mostly-int or mostly-float operands
-- (mixing types rejects most regions), with an occasional stray operand
local ops
local function setflavor(fl)
  if fl == 1 then numk, ops = numki, opsi else numk, ops = numkf, opsf end
end
local function K()
  if R(10) == 1 then return pick(R(2) == 1 and numki or numkf) end
  return pick(numk)
end
local LOC = {"a", "b", "p"}
-- one seed in three: more locals than tier 2 has registers (spilling)
local WIDE = (seed % 3 == 0)
if WIDE then LOC = {"a", "b", "p", "e1", "e2", "e3", "e4", "e5", "e6"} end
-- one seed in four: local tables o, o2 (maybe the same table) whose fields
-- are read and written several times per span (fixed-node field access),
-- rehashed, swapped and rebound mid-loop
local XF = (seed % 4 == 1)
-- one seed in two: no plain calls but inlinable ones (tier 2 rejects a
-- loop with a call it cannot inline); the call-outs that run Lua code are
-- metamethods instead (__concat, __newindex, __len)
local NOCALL = (seed % 2 == 0)

local LEAN = false  -- the current loop: only region opcodes and leaf calls
local lcallx
local function leaf()
  local r = R(12)
  if LEAN and r >= 11 then return R(2) == 1 and lcallx() or "IX" end
  if r <= 5 then return pick(LOC) end
  if r <= 8 then return K() end
  if r == 9 then  -- (AV[IX]: MO in some calls, whose metamethods DUMP)
    if R(4) == 1 then return "AV[IX]" end
    return "t[" .. pick{"1", "2", "3", "IX", "IX"} .. "]"
  end
  if r == 10 then return pick{"U1", "U2", "U3", "c"} end
  if r == 11 and R(4) == 1 then
    if NOCALL then return "(GM .. " .. pick(LOC) .. ")" end
    return "G(" .. pick(LOC) .. ")"
  end
  if r == 11 and R(2) == 1 then  -- a call (inlined small leaf functions)
    local function arg() return pick{pick(LOC), K(), "IX"} end
    return pick{"G1", "G2"} .. "(" .. arg() .. ", " .. arg() .. ")"
  end
  if r == 12 and R(2) == 1 then  -- fields, numeric globals, intrinsics
    return pick{"O.f", "O.g", "O.f", "GV", "math.sqrt(" .. pick(LOC) .. ")",
      "math.abs(" .. pick(LOC) .. ")", "SQ(" .. pick(LOC) .. ")",
      -- builtins in regions (t2bi): through an upvalue or a local slot
      "FLR(" .. pick(LOC) .. ")", "lf(" .. pick(LOC) .. ")", "FLR(" .. pick(LOC) .. " * 0.5)"}
  end
  return "IX"
end
local BORDER = "((#t == 0 or t[#t] ~= nil) and t[#t + 1] == nil and 1 or 0)"
local function nexpr(d)
  d = d or 0
  local r = R(9)
  if d > 1 or r <= 3 then return leaf() end
  if r == 4 then return "(- " .. nexpr(d + 1) .. ")" end
  return "(" .. nexpr(d + 1) .. " " .. pick(ops) .. " " .. nexpr(d + 1) .. ")"
end
-- an expression that holds n temporaries at once (the slots above a call
-- site: caller registers that an inlined callee's frame overlaps)
local function deep(n)
  local x = "(" .. pick(LOC) .. " " .. pick(ops) .. " " .. pick{pick(LOC), "IX"} .. ")"  -- (IX: values that change)
  if n <= 1 then return x end
  return "(" .. x .. " " .. pick(ops) .. " " .. deep(n - 1) .. ")"
end
local function cond()
  local r = R(5)
  if r == 1 then return pick{"", "not "} .. pick(LOC) end
  return nexpr(1) .. " " .. pick{"<", "<=", "==", "~=", ">", ">="} .. " " .. nexpr(1)
end

-- inlining: generated leaf functions, called from the loops through
-- upvalues (L1..L5, reassigned by the driver) and through a local 'cf' of
-- the loop function (closures at several nesting depths, maybe reassigned
-- in the loop).  Arguments come from AV, whose element types
-- change after a few iterations (int, float, string, a table with
-- arithmetic metamethods), so that guards fail inside inlined bodies.
local LEAF = {}      -- {name, np, nr}
local HASCF = false  -- the current function has a local 'cf' (2 params)
local FOCUS          -- the leaf the current function calls (nil: any)
local function lexpr(ps, d)
  d = d or 0
  local r = R(8)
  if d > 1 or r <= 3 then
    return pick{pick(ps), pick(ps), K(), pick{"U1", "U2", "UK"}, R(2) == 1 and "TA[" .. R(3) .. "]" or pick(ps)}
  end
  if r == 4 then return "(- " .. lexpr(ps, d + 1) .. ")" end
  return "(" .. lexpr(ps, d + 1) .. " " .. pick(ops) .. " " .. lexpr(ps, d + 1) .. ")"
end
local function genleaf(name, pure)
  setflavor(R(2))
  local np = R(3)
  local ps = {}
  for k = 1, np do ps[k] = ({"x", "y", "z"})[k] end
  local pl, nr, body = table.concat(ps, ", "), 1
  if R(3) == 1 then
    -- a table parameter (AV at the call, an upvalue of the caller: its
    -- reads in the body are typed and guarded there, and fail when AV's
    -- element types change mid-loop)
    ps = (np == 3) and {"x", "y"} or {"x"}
    local k = R(pure and 3 or 6)
    local e = "v[x]"
    if k == 1 then body = "return " .. e .. " " .. pick(ops) .. " " .. lexpr(ps)
    elseif k == 2 then body = "local z1 = " .. e .. " " .. pick(ops) .. " " .. K() .. "; return z1 " .. pick(ops) .. " v[x + 1]"
    elseif k == 3 then body = "return " .. ps[#ps]                       -- a parameter
    elseif k == 4 then body = "x = x + 1; return " .. e .. " " .. pick(ops) .. " " .. K()  -- writes a parameter
    elseif k == 5 then  -- a store (not idempotent)
      body = "v[x] = v[x] + 1; return v[x + 1] " .. pick(ops) .. " " .. K()
    else body = "local z1 = " .. e .. " " .. pick(ops) .. " " .. K() .. "; return z1, x"; nr = 2 end
    LEAF[#LEAF + 1] = {name = name, np = #ps + 1, nr = nr, tab = true}
    return "local " .. name .. " = function(v, " .. table.concat(ps, ", ") .. ") " .. body .. " end"
  end
  local kind = R(17)
  if R(2) == 1 or pure then kind = R(pure and 6 or 7) end  -- more pure ones
  if kind == 17 then body = "return " .. ps[np]                       -- pure: a parameter
  elseif kind <= 4 then body = "return " .. lexpr(ps)                       -- pure
  elseif kind <= 6 then
    body = "local z1 = " .. lexpr(ps) .. "; local z2 = z1 " .. pick(ops) .. " " .. lexpr(ps) ..
      "; return " .. lexpr({"z1", "z2", ps[1]})
  elseif kind == 7 then body = "local z1 = " .. lexpr(ps); nr = 0          -- pure, no result
  elseif kind == 8 then body = "x = " .. lexpr(ps) .. "; return " .. lexpr(ps)  -- writes a parameter
  elseif kind == 9 then                                                     -- table store
    body = pick{"TA[" .. R(3) .. "] = " .. lexpr(ps), "TA[x] = " .. lexpr(ps)} .. "; return " .. lexpr(ps)
  elseif kind == 10 then body = "UC = " .. lexpr(ps) .. "; return " .. lexpr(ps) .. " + UC"  -- upvalue write
  elseif kind == 11 then body = "local s = 0; for k = 1, 2 do s = s + " .. lexpr(ps) .. " end; return s"
  elseif kind == 12 then pl = "..."; body = "local " .. table.concat(ps, ", ") .. " = ...; return " .. lexpr(ps)
  elseif kind == 13 then body = "return " .. lexpr(ps) .. ", " .. lexpr(ps); nr = 2
  elseif kind == 14 then body = "return " .. pick{"G", "FLR"} .. "(" .. lexpr(ps) .. ")"   -- a call
  elseif kind == 15 then body = "if x > " .. K() .. " then return " .. lexpr(ps) .. " end; return " .. lexpr(ps)
  else body = "return"; nr = 0 end                                          -- no result
  LEAF[#LEAF + 1] = {name = name, np = np, nr = nr}
  return "local " .. name .. " = function(" .. pl .. ") " .. body .. " end"
end
function lcallx()
  local L = (HASCF and R(3) == 1) and {name = "cf", np = 2, nr = 1} or FOCUS or pick(LEAF)
  local np = L.np
  if R(LEAN and 20 or 10) == 1 then np = math.max(0, np + pick{-1, 1}) end  -- wrong arity
  local args = {}
  for k = 1, np do args[k] = pick{pick(LOC), K(), "AV[IX]", "AV[IX]", "IX"} end
  if L.tab and np > 0 then args[1] = "AV" end
  if L.tab and np > 1 then args[2] = pick{"IX", "IX", pick(LOC)} end
  return L.name .. "(" .. table.concat(args, ", ") .. ")", L
end
local function lcall()
  local call, L = lcallx()
  local r = R(8)
  if r == 1 or (L.nr == 0 and R(2) == 1) then return call .. "; " end    -- results unused
  if r == 2 then return "t[IX] = " .. call .. "; " end                  -- stored
  if r == 3 or L.nr == 2 then                                          -- two results
    local l1 = pick(LOC); local l2 = pick(LOC)
    if l2 == l1 then l2 = (l1 == "a") and "b" or "a" end
    return l1 .. ", " .. l2 .. " = " .. call .. "; "
  end
  return pick(LOC) .. " = " .. call .. "; "
end
-- the local 'cf' of a loop function (2 parameters)
local CAPV = {"a", "b", "p", "n", "c", "U1"}
local CFCAP  -- the local of the loop function that 'cf' captures
local function cfexpr()
  local r = R(7)
  local cap = pick(CAPV)
  CFCAP = (r == 1 or r == 2 or r == 6) and cap or nil
  if r == 1 then return "function(x, y) return x " .. pick(ops) .. " " .. cap .. " end" end
  if r == 2 then return "(function() return function(x, y) return x " .. pick(ops) .. " " .. cap .. " end end)()" end
  if r == 3 then return "(function() local w = " .. cap .. "; return function(x, y) return x + w end end)()" end
  if r == 4 then return "MKA(" .. K() .. ")" end
  if r == 5 then return pick{"CA1", "CA2", "CT"} end
  if r == 6 then return "function(x, y) return x * y - " .. cap .. " end" end
  return pick(LEAF).name
end
local xstmt
local function stmt(depth)
  if XF and R(6) == 1 and not LEAN then return xstmt() end
  if R(LEAN and 3 or 4) == 1 then return lcall() end
  if HASCF and R(12) == 1 then
    return "if " .. cond() .. " then cf = " .. pick{"CA1", "CA2", "CT", "math.abs", pick(LEAF).name, "U4"} .. " end; "
  end
  local r = R(22)
  if LEAN and r >= 13 then r = 1 end
  -- fields with constant keys, numeric globals (typed loads/stores)
  if r == 20 then return "O." .. pick{"f", "g"} .. " = " .. nexpr(1) .. "; " end
  if r == 21 then return "GV = " .. nexpr(1) .. "; " end
  if r == 22 then return pick(LOC) .. " = O." .. pick{"f", "g"} .. " + " .. leaf() .. "; " end
  -- call-outs (instructions a region runs through their tier-1 stencil)
  if r == 13 and NOCALL then return pick(LOC) .. " = GM .. " .. nexpr(1) .. "; " end
  if r == 13 then return pick(LOC) .. " = G(" .. nexpr(1) .. "); " end
  if r == 15 and NOCALL then return "SLM.v = " .. pick{"1", "2.5", "'x'", "nil", "MX"} .. "; " end
  if r == 14 then return "t.f = " .. nexpr(1) .. "; " .. pick(LOC) .. " = t.f; " end
  if r == 15 then return "SL(" .. pick{"1", "2.5", "'x'", "nil", "MX"} .. "); " end
  -- '#t': t has holes, so any border is a legal result, and stock Lua 5.5
  -- picks one with the per-process random seed (ltable.c hash_search).
  -- Print only whether the result is a border (always 1 without __index;
  -- always 0 with mk(5)'s __index, which hides the holes from t[k])
  if r == 16 then return pick(LOC) .. " = " .. pick{BORDER, pick(LOC) .. " ^ 2", "U4 .. ''", "-" .. BORDER} .. "; " end
  if r == 17 then return "U3 = " .. pick(LOC) .. "; " end
  -- a small loop nest (inner loop with an inlinable call and a field)
  if r == 18 and depth < 1 then
    if R(2) == 1 then
      return "for q = " .. pick{"1, 3", "1, 2.5", "0, -1, -1", "1, 4"} .. " do " ..
        pick(LOC) .. " = G1(" .. pick(LOC) .. ", q); " ..
        pick{"", "t.g = q; ", pick(LOC) .. " = " .. nexpr(1) .. "; "} .. "end; "
    end
    -- a loop nest in the region: integer bounds (sometimes not: zero or
    -- float steps, non-numbers), fields, intrinsics, breaks, gotos
    local s = "for q = " .. pick{"1", "0", "IX", "-2", "(a % 5)"} .. ", " ..
      pick{"3", "N", "4", "IX + 2", "-1", "(b % 7)"} ..
      pick{"", "", ", 1", ", 2", ", -1", ", c", ", 0"} .. " do "
    for _ = 1, R(3) do
      local k = R(6)
      if k == 1 then s = s .. pick(LOC) .. " = " .. pick(LOC) .. " + q; "
      elseif k == 2 then s = s .. pick(LOC) .. " = O." .. pick{"f", "g"} .. " * q; "
      elseif k == 3 then s = s .. "O." .. pick{"f", "g"} .. " = " .. nexpr(1) .. "; "
      else s = s .. stmt(depth + 1) end
    end
    return s .. "end; "
  end
  -- the inlined callee replaced by a call-out (fresh Proto, maybe at the
  -- address of the one just collected)
  if r == 19 then return NOCALL and "SWM.v = 1; " or "SW(); " end
  r = R(12)
  if r <= 4 then return pick(LOC) .. " = " .. nexpr() .. "; " end
  if r == 5 then return pick(LOC) .. " = " .. pick(LOC) .. "; " end
  if r == 6 then return "t[" .. pick{"IX", "IX", "1", "2", "9", "(IX + 1)"} .. "] = " .. nexpr(1) .. "; " end
  if r == 7 then return "if " .. cond() .. " then break end; " end
  if r == 8 then return "if " .. cond() .. " then goto cont end; " end
  if r == 9 then return pick(LOC) .. " = t[" .. pick{"IX", "IX", "1"} .. "]; " end
  if r == 10 and R(3) == 1 and not LEAN then  -- a builtin callee chosen in the loop
    return "do local h = lf; if " .. cond() .. " then h = " .. pick{"SQ", "FLR"} ..
      " end; " .. pick(LOC) .. " = h(" .. nexpr(1) .. ") end; "
  end
  if depth < 2 then
    local s = "if " .. cond() .. " then " .. stmt(depth + 1)
    if R(2) == 1 then s = s .. "else " .. stmt(depth + 1) end
    return s .. "end; "
  end
  return pick(LOC) .. " = " .. K() .. "; "
end

function xstmt()
  local r, l = R(11), pick(LOC)
  -- a metamethod call-out (#RM: __len runs RH on RO) between accesses;
  -- plain calls reject the region, metamethods are call-outs
  if r == 8 then return l .. " = o.f; RO = o" .. pick{"", "", "", "2"} .. "; " .. l .. " = " .. l .. " + #RM + o.f + o.g; " end
  -- a store through the (maybe aliased) o2 of a value whose type changes
  -- between calls and in RH, then reads through o in the same span
  if r == 9 then return "o2.f = SV; " .. l .. " = o.g + o.f; " .. pick(LOC) .. " = o.f; " end
  -- inner while/repeat loops over the same fields
  if r == 10 then
    return "do local w = 0; while w < " .. pick{"2", "3", "N"} .. " do " .. l .. " = " .. l ..
      " + o.f; o2.g = o2.g + " .. leaf() .. "; w = w + 1 end end; "
  end
  if r == 11 then
    return "do local w = 0; repeat " .. l .. " = o.g + o2.f; o.f = " .. l .. " * 0.5; w = w + 1 until w >= 3 or w >= " ..
      pick{"2", "c", "IX"} .. " end; "
  end
  if r == 1 then return l .. " = o.f + o.g; o.g = " .. l .. " * 0.5; " .. pick(LOC) .. " = o.g - o.f; " end
  if r == 2 then return "o2.f = " .. nexpr(1) .. "; " .. l .. " = o.f + o2.f + o.g; " end
  if r == 3 and NOCALL then r = 8 end
  if r == 3 then return l .. " = o.f; RH(o, IX); " .. l .. " = " .. l .. " + o.f + o.g; " end
  if r == 4 then return "o.g = " .. pick{l, "U3", "U1", K()} .. "; " .. l .. " = o.g + o.f; " end
  if r == 5 then return "o, o2 = o2, o; " .. l .. " = o.f - o2.g; " end
  if r == 6 then return l .. " = o.f; if " .. cond() .. " then o = O end; " .. l .. " = " .. l .. " + o.f * o.g; " end
  return "o.f = o.f + " .. leaf() .. "; o2.g = o2.g * 0.5; " .. l .. " = o.f + o2.g; "
end

local P = {}
local function w(s) P[#P + 1] = s end
w("-- generated by fuzzgen_t2.lua seed " .. seed)
w("local DUMPON = " .. tostring(seed % 3 ~= 2))
w([[
local MX, MN = math.maxinteger, math.mininteger
local OUT = {}
local function canon(x)
  local tx = type(x)
  if tx == "number" then
    if x ~= x then return "nan" end
    if math.type(x) == "integer" then return tostring(x) end
    return string.format("%.17g", x) .. (x == 0 and 1/x < 0 and "(-0)" or "")
  elseif tx == "table" then return "tbl"
  elseif tx == "function" then return "fn"  -- (UJ: a function where a number was)
  elseif tx == "string" then return string.format("%q", x)
  else return tostring(x) end
end
local function out(...) local t = table.pack(...); for i = 1, t.n do t[i] = canon(t[i]) end
  OUT[#OUT + 1] = table.concat(t, ",") end
-- DUMP: every slot of the two frames below the metamethod that calls it
-- (debug.getlocal, '(temporary)' slots included), so that the dead slots
-- a region leaves are observed: the slots of an inlined callee after a
-- restart at its CALL (the real call's metamethod sees its own frame and
-- the caller's) and after the body's return (a later metamethod of the
-- caller sees the dead callee frame); bounded per program
-- (two seeds in three; those stop the collector: an atomic step clears
-- the dead part of a frame above the top of the instruction that ran it,
-- at points that depend on memory accounting, which the dumps would see)
local DN = {}  -- dumps per tag (none unless DUMPON)
if DUMPON then collectgarbage("stop") end
local function DV(v)
  local tv = type(v)
  if tv == "number" or tv == "string" or tv == "boolean" or tv == "nil" then return canon(v) end
  return tv
end
local function DUMP(tag)
  DN[tag] = (DN[tag] or 0) + 1
  if not DUMPON or DN[tag] > 150 then return end
  for lv = 3, 4 do
    local s = {tag, lv}
    for i = 1, 250 do
      local n, v = debug.getlocal(lv, i)
      if n == nil then break end
      if n ~= "(temporary)" or debug.getinfo(1, "l").currentline < 0 then  -- (stripped)
        s[#s + 1] = n .. "=" .. DV(v)
      end
    end
    OUT[#OUT + 1] = table.concat(s, " ")
  end
end
local U1, U2, U3 = 1, 2.5, 3
local U4 = "s"
local gcount = 0
-- call-out helpers: G returns its argument or, now and then, another
-- type; SL changes a local of its caller (a, b or c) with debug.setlocal
local function G(x)
  gcount = gcount + 1
  local r = gcount % 13
  if r == 0 then return 0.5 elseif r == 5 then return 7 elseif r == 9 and gcount % 3 == 0 then return nil end
  return x
end
local function SL(v)
  gcount = gcount + 1
  if gcount % 4 == 0 then debug.setlocal(2, 1 + gcount % 3, v) end
end
local mt = {__index = function(t, k) DUMP("ix") return 0.25 end,
  __newindex = function(t, k, v) rawset(t, k, v) end,
  __add = function(a, b) return 1 end, __lt = function() return true end}
local function mk(kind)
  if kind == 1 then return {1, 2, 3, 4, 5, 6, 7, 8} end
  if kind == 2 then return {1.5, 2.5, -0.0, 4.5, 0/0, 6.5, 7.5, 8.5} end
  if kind == 3 then return {1, 2.5, 3, 4.5, 5, 6.5, 7, 8.5} end
  if kind == 4 then return {1, 2, nil, 4, 5, nil, 7, 8} end
  if kind == 5 then return setmetatable({1, 2, 3, nil, 5, 6, nil, 8}, mt) end
  if kind == 6 then return {MX, MN, -1, 0, 1, 2, 3, 4} end
  if kind == 7 then return {1, "2", 3, {}, 5, 6, 7, 8} end
  return {}
end
local LF = {
  function(x, y) return x + y end,
  function(x, y) local z = x * y - 1; return z / 2 end,
  function(x, y) return x * 3 - y end,
  function(x, y) x = x + 1; return x * y end,
  function(x, y) return (x // 3) + (y % 5) end,
  function(x, y) return -x end,
  function(x, y) return 2.5 * x + y * 0.5 end,
  function(x, y) return x & 7 | y << 2 end,
  function(x, y) return x end,
  function(x, y) local a, b, c, d = x + 1, y + 2, x * y, x - y; return (a * b + c) * d end,
  math.max,
}
local G1, G2 = LF[1], LF[2]
local SRC = {"return function(x, y) return x + y * 2 end",
  "return function(x, y) return x - y * 2 end",
  "return function(x, y) return x * 0.5 end"}
local swn = 0
local function SW()
  swn = swn + 1
  if swn % 7 == 0 then
    G1 = nil; collectgarbage()
    G1 = load(SRC[swn % 3 + 1])()
  end
end
local SQ = math.sqrt
local FLR = math.floor
local GM = setmetatable({}, {__concat = function(a, b) return G(b) end})
local SLM = setmetatable({}, {__newindex = function(t, k, v)
  gcount = gcount + 1
  if gcount % 4 == 0 then debug.setlocal(2, 1 + gcount % 3, v) end
end})
local SWM = setmetatable({}, {__newindex = function() SW() end})
O = {f = 1, g = 2.5}
GV = 0
local function mkO(k)
  if k == 1 then return {f = 1, g = 2.5} end
  if k == 2 then return {f = 1.5, g = 2, h = 0} end
  if k == 3 then return {g = 1} end
  if k == 4 then return setmetatable({g = 1}, {__index = {f = 3},
    __newindex = function(t, k, v) rawset(t, k, v) end}) end
  if k == 5 then return {f = "3", g = 1} end
  if k == 6 then return 42 end
  if k == 7 then local t = {f = 0.5}; t.x1, t.x2, t.x3 = 1, 2, 3; t.g = 7; return t end
  return {f = 2, g = -0.0}
end
local SV
local rhn = 0
local function RH(x, i)  -- call-out: rehash, move keys, change types
  local tx = type(x)  -- (without the local a region leaves no name there)
  if tx ~= "table" then return end
  rhn = rhn + 1
  local r = (rhn + (math.type(i) == "integer" and i or 0)) % 11
  if r == 0 then x["k" .. rhn % 40] = rhn
  elseif r == 1 then local v = rawget(x, "f"); x.f = nil; x.f = v
  elseif r == 2 then for q = 1, 20 do x["z" .. q] = q end
  elseif r == 3 then for q = 1, 20 do x["z" .. q] = nil end
  elseif r == 4 then x.g = (rhn % 2 == 0) and 1 or 2.5
  elseif r == 5 then O = mkO(rhn % 8 + 1)
  elseif r == 6 then x.f = 3
  elseif r == 7 then x.f = "2"; SV = (rhn % 3 == 0) and 0.5 or nil
  elseif r == 8 then setmetatable(x, {__index = function() return 0.5 end}); x.g = nil
  elseif r == 9 then SV = (rhn % 2 == 0) and 2 or 1.5 end
end
RO = false
local RM = setmetatable({}, {__len = function() RH(RO, rhn); return 1 end})
SV = 1.5
local vals = {0, 1, -1, 2, 3, 7, 0.5, -2.5, -0.0, 1/0, 0/0, MX, MN, 2^53, nil, false, true, "3", "x", 10, 4.0}
local UK, UC = 3, 0
local TA = {1, 2.5, 3, 4}
local MOF = function() DUMP("mo") return 1 end
local DHT = setmetatable({}, {__add = function() DUMP("end") return 0 end})
local MO = setmetatable({}, {__add = MOF, __sub = MOF, __mul = MOF, __div = MOF,
  __mod = MOF, __idiv = MOF, __unm = MOF, __pow = MOF, __band = MOF, __bor = MOF,
  __bxor = MOF, __shl = MOF, __shr = MOF, __lt = function() return false end,
  __le = function() return true end})
local function mkav(kind)
  local v = {}
  for i = -2, 12 do
    local x = i
    if kind == 2 and i > 4 then x = i + 0.5
    elseif kind == 3 and i > 5 then x = tostring(i)
    elseif kind == 4 and i > 2 then x = MO
    elseif kind == 5 then x = i * 0.25
    elseif kind == 6 and i % 4 == 0 then x = 2^53 end
    v[i] = x
  end
  return v
end
local AV = mkav(1)
local function MKA(k) return function(x, y) return x * k + y end end
local CA1, CA2 = MKA(1), MKA(2.5)
local CT = setmetatable({}, {__call = function(self, x, y) return 7 end})
]])
local NL = R(4) + 1
for k = 1, NL do w(genleaf("L" .. k, k == 1 and R(6) > 1)) end
w("local LALT = {" .. (function() local t = {} for k = 1, NL do t[k] = "L" .. k end
  return table.concat(t, ", ") end)() .. ", CA1, CA2, CT, math.abs, MKA(0.5)}")
-- debug.upvaluejoin into the running frame: UJ(f, g) joins f's upvalues
-- U1 U2 U3 UK UJV (if f is a Lua function that has them) to g's first
-- upvalue, UJ1(f, name, g) the one called 'name'; without g, both
-- restore the program's own variables (RU)
w([[
local UJV = 2
local LJ = function(x) return x + UJV end
local RU = {UJV = function() return UJV end, U1 = function() return U1 end, U2 = function() return U2 end,
  U3 = function() return U3 end, UK = function() return UK end,
  TA = function() return TA end, AV = function() return AV end,
  FLR = function() return FLR end, SQ = function() return SQ end,
  L1 = function() return L1 end}
local JNUM = {U1 = true, U2 = true, U3 = true, UK = true, UJV = true}
local function UJ1(f, nm, g)
  local tf = type(f)
  if tf ~= "function" then return end
  for k = 1, 255 do
    local n = debug.getupvalue(f, k)
    if n == nil then return end
    if (nm == nil and JNUM[n]) or n == nm then
      local h = g or RU[n]
      if h then debug.upvaluejoin(f, k, h, 1) end
    end
  end
end
local function UJ(f, g) UJ1(f, nil, g) end]])
local NF, FL = R(3) + 1, {}
local RU_NAMES = {UJV = 1, U1 = 1, U2 = 1, U3 = 1, UK = 1, TA = 1, AV = 1, FLR = 1, SQ = 1, L1 = 1}
for f = 1, NF do
  FL[f] = R(2); setflavor(FL[f])
  w("local function F" .. f .. "(a, b, c, t, N)")
  w("  local p, n = " .. K() .. ", 0")
  w("  local DH = DHT")
  w("  local lf = " .. pick{"FLR", "FLR", "SQ", "math.abs"})
  HASCF = R(2) == 1
  LEAN = R(3) <= 2
  FOCUS = (R(3) <= 2) and pick(LEAF) or nil
  local FORCE = (f == 1 or R(2) == 1)  -- a loop that calls L1 (mostly pure)
  if FORCE then LEAN, FOCUS = true, LEAF[1] end
  if HASCF then
    if R(4) == 1 then  -- captured slot closed by a block end, then reused
      CFCAP = nil
      w("  local cf; do local zz = " .. K() .. "; cf = function(x, y) return x * zz + y end end")
    else w("  local cf = " .. cfexpr()) end
  end
  if XF then w("  local o, o2 = O, " .. pick{"O", "mkO(1)", "mkO(7)", "mkO(2)", "O"}) end
  if WIDE then
    w("  local e1, e2, e3 = " .. K() .. ", " .. K() .. ", " .. K())
    w("  local e4, e5, e6 = " .. K() .. ", " .. K() .. ", " .. K())
  end
  -- (in one function in three) upvalues joined, for some calls, to a
  -- local the loop may write (kept in a register by tier 2): the numeric
  -- upvalues of a leaf the loop may call (inlined) or of this function
  -- itself (read in the loop); or one upvalue of a leaf or of this
  -- function (a table, a builtin, its callee L1), of a direct child jf
  -- (re-joined from the parameter c), or of 'cf' (what it
  -- captured); the program's variables are restored at the next call
  -- and after the loop
  local JT, JN, JR, JV
  if R(3) == 1 then
    local r = R(HASCF and 5 or 4)
    local leaf = (FOCUS and R(3) > 1) and FOCUS.name or "L" .. R(NL)
    if r == 1 then JT = leaf
    elseif r == 2 then JT = "F" .. f
    elseif r == 3 then JT, JN = pick{leaf, "F" .. f}, pick{"TA", "AV", "FLR", "SQ", "L1"}
    elseif r == 4 then JT, JN = "jf", "c"
    else JT, JN = "cf", CFCAP or pick{"a", "b", "c", "p", "n", "zz", "w", "k"} end
    if not JN then JR = "UJ(" .. JT .. ")"
    elseif RU_NAMES[JN] then JR = "UJ1(" .. JT .. ", \"" .. JN .. "\")" end
    local loc = (R(4) == 1) and pick{"c", "n", "lf"} or pick(LOC)
    if r == 4 then w("  local jf = function(x) return x + c end") end
    if (r <= 2 and R(2) == 1) or r == 4 then
      -- a local the loop writes, read in the loop through an upvalue
      -- joined to it: of the leaf LJ (inlined), of this function (UJV),
      -- of a direct child jf (inlined; statically its upvalue is the
      -- parameter c, which the loop does not write)
      JV = (r == 1) and "LJ(IX)" or (r == 2) and "UJV + IX" or "jf(IX)"
      if r == 1 then JT = "LJ"; JR = "UJ(LJ)" end
      loc = "jv"
      w("  local jv = 0")
    end
    if JR then w("  " .. JR) end
    w("  local jc = function() return " .. loc .. " end")
    w("  if N % " .. pick{"2", "3", "1"} .. " == " .. pick{"0", "1"} .. " then " ..
      (JN and "UJ1(" .. JT .. ", \"" .. JN .. "\", jc)" or "UJ(" .. JT .. ", jc)") .. " end")
  end
  local hdr, IX = R(3)
  if hdr == 1 then
    IX = "n"
    w("  n = 1")
    w("  while n <= N do")
  else
    local st = pick{"1", "1", "2", "-1", "0.5", "-0.25"}
    if LEAN and (R(3) > 1 or FORCE) then st = pick{"1", "1", "2", "-1"} end  -- integer keys
    local lo, hi
    if st:sub(1, 1) == "-" then lo, hi = pick{"N", "N + 0.5", "8"}, pick{"1", "0", "-2"}
    else lo, hi = pick{"1", "0", "-2", "0.5"}, pick{"N", "N + 0.5", "8"} end
    if LEAN and st:find("%.") == nil and lo == "0.5" then lo = "1" end
    IX = "i"
    w("  for i = " .. lo .. ", " .. hi .. ", " .. st .. " do")
  end
  if FORCE and HASCF and CFCAP and R(2) == 1 then
    -- cf reads a local the loop writes just before the call (an alias:
    -- not inlined)
    local l = (CFCAP == "a" or CFCAP == "b" or CFCAP == "p") and CFCAP or pick(LOC)
    w("    " .. (l .. " = " .. l .. " + IX; " .. pick(LOC) .. " = cf(IX, " .. pick(LOC) .. "); "):gsub("IX", IX))
  elseif FORCE then  -- one call of L1 with one result (its arity, or one less)
    local args = {}
    local np = LEAF[1].np - ((R(6) == 1) and 1 or 0)
    for k = 1, np do args[k] = pick{pick(LOC), "AV[IX]", "AV[IX]", "IX"} end
    if LEAF[1].tab and np > 0 then args[1] = "AV" end
    if LEAF[1].tab and np > 1 then args[2] = "IX" end
    local pre = (R(3) > 1) and (pick(LOC) .. " = " .. deep(R(3) + 3) .. "; ") or ""
    w("    " .. (pre .. pick{pick(LOC) .. " = ", "t[IX] = ", "t[IX] = ", ""} .. "L1(" .. table.concat(args, ", ") .. "); "):gsub("IX", IX))
  end
  if JV then w("    " .. ("jv = jv + 1; " .. pick(LOC) .. " = " .. JV .. "; "):gsub("IX", IX)) end
  for _ = 1, FORCE and R(3) - 1 or LEAN and R(3) or R(5) + (WIDE and 4 or 1) do w("    " .. (stmt(0):gsub("IX", IX))) end
  w("    ::cont::")
  if hdr == 1 then w("    n = n + 1") end
  w("  end")
  if JR then w("  " .. JR) end
  w("  local _q = DH + 0")  -- (DUMP of this frame: every slot the loop left)
  w(WIDE and "  return a, b, c, p, n, e1, e2, e3, e4, e5, e6" or "  return a, b, c, p, n")
  w("end")
end
w("for it = 1, 40 do")
w("  local h = (it * 7 + " .. R(100) .. ") % 23")
w("  if it % 5 == 0 then U1 = vals[it % #vals + 1] end")
w("  if it % 7 == 0 then U2 = (it % 2 == 0) and 0.5 or 3 end")
w("  if it % 11 == 0 then U3 = vals[(it * 3) % #vals + 1] end")
w("  if it % 6 == 0 then G1 = LF[(h + it) % #LF + 1] end")
w("  if it % 13 == 0 then G2 = LF[(h * 3) % #LF + 1] end")
w("  if it == 33 then G2 = mt end")
w("  if it % 4 == 1 then AV = mkav(h % 6 + 1) end")
for k = 1, NL do
  w("  if it % " .. pick{"6", "9", "14", "17"} .. " == " .. R(5) .. " then L" .. k .. " = LALT[(h + " .. k .. ") % #LALT + 1] end")
end
w("  if it % 10 == 3 then TA = {1, 2.5, 3, 4} end")
w("  if it % 3 == 0 then O = mkO(h % 8 + 1) end")
if XF then w("  if it % 4 == 2 then SV = vals[(h + 3) % #vals + 1] end") end
w("  if it % 4 == 0 then GV = vals[(h + 1) % #vals + 1] end")
w("  if it % 10 == 0 then SQ = (it % 20 == 0) and math.abs or math.sqrt end")
w("  if it == 27 then SQ = G end")
w("  if it % 8 == 0 then FLR = (it % 16 == 0) and math.floor or (it == 24) and G or math.abs end")
w("  if it % 9 == 0 then FLR = math.floor end")
for f = 1, NF do
  setflavor(FL[f])
  w("  do")
  w("    local tk = (it < 20) and " .. (FL[f] == 1 and pick{1, 6} or 2) .. " or (h % 8 + 1)")
  w("    local t = mk(tk)")
  w("    local a, b, c")
  w("    if it < 15 then a, b, c = " .. K() .. ", " .. K() .. ", " .. K())
  w("    else a, b, c = vals[h % #vals + 1], vals[(h * 5) % #vals + 1], vals[(h * 3 + it) % #vals + 1] end")
  w("    out(" .. f .. ", it, pcall(F" .. f .. ", a, b, c, t, (it % 9) + 1))")
  w("    if type(O) == 'table' then out(rawget(O, 'f'), rawget(O, 'g'), GV) end")
  w("    local s = {} for x = 1, 9 do s[x] = canon(rawget(t, x)) end out(table.concat(s, \" \"))")
  w("  end")
end
w("end")
w("print(table.concat(OUT, '\\n'))")
print(table.concat(P, "\n"))
