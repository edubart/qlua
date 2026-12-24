-- testes-jit/fuzzgen_table.lua SEED [NSTMTS] > prog.lua
-- Random programs aimed at the TABLE family (ljit_s_table.c): constant-key
-- gets/sets (per-site node caches), the class idiom through __index tables
-- and SELF, metatables swapped and __index/__newindex/__len changed
-- mid-loop, integer/float/string/NaN/long-string keys, array holes, rehash
-- (keys added and removed in bulk), GC steps in every mode, _ENV with a
-- metatable, loops over ipairs and next (the table changed in the body).  Deterministic
-- per seed; every operation's result goes to a
-- log printed at the end, errors included (addresses stripped).  The length
-- operator is reported as "is a border" (the border itself depends on the
-- string hash seed, which stock Lua randomizes per run).
-- Compare with stock: testes-jit/fuzz.sh --gen table --stock --seeds 1..2000.
-- Frame dumps (FUZZ_DUMP=1 in the generator's environment, even seeds):
-- every slot of the frames below a metamethod
-- (debug.getlocal, '(temporary)' slots included), from the metamethods of
-- the program and from a probe '_ = DX.d' (an __index function, called
-- at the frame's ci->top, so it sees the whole frame) after statements,
-- so that what each instruction leaves in the dead slots above the live
-- registers is compared too (luaV_finishset's anchor, metamethod
-- frames, C functions' pushes).  Those seeds stop the collector and
-- collect only in full: an atomic step clears the dead part of every
-- stack, at points that depend on memory accounting.  Off by default:
-- what stock leaves in dead slots also depends on the string-hash seed
-- and on heap addresses (whether an insertion rehashes, through
-- luaV_finishset), so compare binaries built with a fixed seed
-- (LOCAL="'-Dluai_makeseed()=0x5eedu'") and run under 'setarch -R', or
-- the JIT modes against 'off' of the same binary (README.md).
local seed = tonumber(arg[1]); math.randomseed(seed)
local DUMPON = os.getenv("FUZZ_DUMP") == "1" and seed % 2 == 0
local NST = tonumber(arg[2]) or 40
local R = math.random
local function pick(t) return t[R(#t)] end
local TV = {"t1", "t2", "t3", "t4"}
local CV = {"c1", "c2", "c3"}
local KEYS = {"a", "b", "x", "y", "m", "n", "__index", "k1", "k2"}
local VALS = {"nil", "i", "'s'..i", "{}", "true", "false", "1.5", "-0.0", "i*1.0", "F", "t1", "c1"}
local IK = {"1", "2", "3", "0", "-1", "4", "8", "9", "17", "i", "i%5", "-i"}
local function tab() return R(5) == 1 and pick(CV) or pick(TV) end
local function val() return pick(VALS) end
local out = {}
local function emit(s)
  if DUMPON and R(3) == 1 then s = s .. "; local _ = DX.d" end
  if R(3) == 1 then out[#out+1] = "  " .. s else out[#out+1] = "  E(function() " .. s .. " end)" end
end
-- functions called without a C frame (ljit_r_lib.c), on a new sequence
-- (its border does not depend on the hash seed) or on a wrong argument
local SEQ = {"{}", "{1}", "{1, 2, 3}", "{'a', 'b', 'c', nil}", "{i, 2, nil, nil}", "{[1] = 'a', [2] = 'b'}",
  "{'a', 1.5, true}", "{t1, F, 'x', nil}", "{'a', 'b', nil, nil, nil, nil}"}
local BAD = {"nil", "1", "'q'", "true", "F", "2.0", "1.5", "'2'", "2*5e-324"}
local POS = {"-1", "0", "1", "1", "1", "2", "2", "3", "4", "5", "9", "i%4"}
local function libcall()
  local function pos() return R(5) == 1 and pick(BAD) or pick(POS) end
  local q = R(12) == 1 and pick(BAD) or "q"
  local f = pick({"unpack", "remove", "insert", "insert", "concat", "setmt"})
  local a = {q}
  if f == "insert" then
    for j = 2, R(12) == 1 and R(4) or R(2, 3) do a[j] = j == 2 and R(3) > 1 and pos() or val() end
  elseif f == "concat" then
    if R(2) == 1 then a[2] = pick({"','", "''", "S", "1", "nil", "F"}) end
    if R(4) == 1 then a[2] = a[2] or "','"; a[3] = pos() end
  elseif f == "setmt" then
    a[2] = pick({"MT[" .. R(6) .. "]", "nil", "{__index = {z = i}}", "1"})
    if R(8) == 1 then a[3] = "1" end
  else for j = 2, R(3) do a[j] = pos() end end
  if R(20) == 1 then a = {} end
  local call = (f == "setmt" and "setmetatable" or "table." .. f) .. "(" .. table.concat(a, ", ") .. ")"
  local mt = R(4) == 1 and ("setmetatable(q, MT[%d]); "):format(R(6)) or ""
  local use = R(3) == 1 and ("OV((function() return %s end)())"):format(call)
    or f == "insert" and call or R(2) == 1 and ("OV(%s)"):format(call)
    or ("local a, b, c = %s; OV(a, b, c)"):format(call)
  emit(("local q = %s; %sE(function() %s end); for j = 1, 6 do O(rawget(q, j)) end"):format(pick(SEQ), mt, use))
end
-- appends at the end of the array part ('appendarray', ljit_r_table.c),
-- also past holes, after nil, with a hash part or a metatable; then the
-- keys in 'next' order (integers: no hash seed in it), which tells the
-- array part from the hash part
local function append()
  local mk = pick({"{}", "{1}", "{1, 2, 3}", "{unpack(PAD, 1, %d)}", "{unpack(PAD, 1, %d)}",
    "table.move(PAD, 1, %d, 1, table.create(%d))", "table.create(%d)"}):gsub("%%d", R(20))
  local s = {("local q = %s; local n = #q"):format(mk)}
  for _ = 1, R(3) == 1 and R(3) or 0 do s[#s+1] = ("q[%d] = nil"):format(R(20)) end
  if R(8) == 1 then s[#s+1] = "q.x = 1; q.x = nil" end
  if R(8) == 1 then s[#s+1] = ("setmetatable(q, MT[%d])"):format(R(6)) end
  local v = function() return R(6) == 1 and "nil" or pick({"i", "j", "'s'", "{i}", "1.5", "true"}) end
  for _ = 1, R(3) do
    s[#s+1] = R(3) == 1 and ("q[%d] = %s"):format(R(9), v():gsub("j", "i"))
      or ("for j = 1, %d do n = n + 1; q[n%s] = %s end"):format(R(20), R(10) == 1 and "+1" or "", v())
  end
  emit(table.concat(s, "; ") .. "; for k, v in next, q do O(k); O(type(v)) end; OL(q, #q)")
end
local stmts = {
  append, append,
  libcall, libcall, libcall,
  -- objects reachable only through an old table, or its metatable
  function() emit(("table.insert(SQ, %s{v = i}); if #SQ > %d then O(table.remove(SQ, 1).v) end"):format(pick({"", "1, ", "#SQ, "}):gsub("#SQ", "#SQ + 1"), R(30))) end,
  function() emit("for j = 1, #SQ do O(SQ[j].v) end") end,
  function() emit(("setmetatable(OLD[%d], {__index = {v = i}})"):format(R(4))) end,
  function() emit("for j = 1, 4 do O(OLD[j].v) end") end,
  function() emit(("O(%s.%s)"):format(tab(), pick(KEYS))) end,
  function() emit(("O(%s.%s)"):format(tab(), pick(KEYS))) end,
  function() emit(("%s.%s = %s"):format(tab(), pick(KEYS), val())) end,
  function() emit(("%s.%s = %s"):format(tab(), pick(KEYS), val())) end,
  function() emit(("O(%s[%s])"):format(tab(), pick(IK))) end,
  function() emit(("%s[%s] = %s"):format(tab(), pick(IK), val())) end,
  function() emit(("O(%s[KS[(i+%d)%%#KS+1]])"):format(tab(), R(20))) end,
  function() emit(("%s[KS[(i+%d)%%#KS+1]] = %s"):format(tab(), R(20), val())) end,
  function() local x = tab(); emit(("OL(%s, #%s)"):format(x, x)) end,
  function() emit(("O(%s:m())"):format(tab())) end,
  function() emit(("O(%s:n(i))"):format(tab())) end,
  function() emit(("setmetatable(%s, MT[%d])"):format(pick(TV), R(6))) end,
  function() emit(("setmetatable(%s, MT[%d])"):format(pick(CV), R(6))) end,
  function() emit(("%s.__index = %s"):format(pick(CV), pick({"c1", "c2", "c3", "nil", "IF", "t1"}))) end,
  function() emit(("%s = %s"):format(pick(TV), pick({"{}", "{a=i, b=2, x=3}", "{1, 2, 3}", "{1, nil, 3, x=i}", "t1", "t2", "c1", "N", "S"}))) end,
  function() emit(("for j = 1, %d do %s['r'..j] = j end"):format(R(40), tab())) end,
  function() emit(("for j = 1, %d do %s['r'..j] = nil end"):format(R(40), tab())) end,
  function() emit(("for j = 1, %d do %s[j] = j end"):format(R(40), tab())) end,
  function() emit(("for j = %d, 1, -1 do %s[j] = nil end"):format(R(40), tab())) end,
  function() emit(DUMPON and "collectgarbage()" or pick({"collectgarbage('step', 0)", "collectgarbage()", "collectgarbage('step', 1)"})) end,
  function() emit(("rawset(%s, %q, %s)"):format(tab(), pick(KEYS), val())) end,
  function() emit(("O(rawget(%s, %q))"):format(tab(), pick(KEYS))) end,
  function() emit(("%s.m = %s"):format(pick(CV), pick({"M1", "M2", "nil", "1"}))) end,
  function() emit(pick({"O(gv1)", "gv1 = i", "gv2 = {}", "O(gv2)", "gv1 = nil", "O(gv3)", "setmetatable(_ENV, MT[%d])", "O(math.pi)"}):format(R(6))) end,
  function() emit(("%s.%s = %s.%s"):format(tab(), pick(KEYS), tab(), pick(KEYS))) end,
  function() emit(("for k, v in ipairs(%s) do O(k); O(v); if k > %d then break end end"):format(tab(), R(40))) end,
  function() local x = tab(); emit(("for k, v in ipairs(%s) do O(v); %s[k + %d] = %s; if k > 40 then break end end"):format(x, x, R(3) - 1, val())) end,
  -- loops over 'next': integer and float keys only (their order is that of stock)
  function()
    local t = {}
    for j = 1, R(0, 6) do t[j] = R(4) == 1 and "nil" or val() end
    for j = 1, R(0, 6) do t[#t + 1] = "[" .. pick{"100", "i*50", "-3", "1.5", "2^53", "7", "9"} .. (R(2) == 1 and "" or "+" .. R(90)) .. "] = " .. val() end
    local change = pick{"", "", "w[k] = nil", "w[k] = i", "w[k] = nil; collectgarbage()", "if n == 2 then w[1] = nil; w[2] = nil end",
      "w[n * 7] = n", "w[k] = nil; for j = 1, 30 do w[j * 11] = j end", "w = {}", "if n == 2 then nx = rawlen end",
      "if n == 2 then debug.setlocal(1, 8, " .. pick{"1", "3", "'none'", "2.0", "nil", "F"} .. ") end"}
    emit("local n, nx, w = 0, next, {" .. table.concat(t, ", ") .. "}; local w0 = w; for " .. pick{"k", "k, v", "k, v", "k, v, x"} ..
      " in " .. pick{"pairs(w)", "nx, w", "nx, w, nil", "nx, w, 1", "nx, w, 3.0", "nx, " .. tab() .. " and w"} ..
      " do n = n + 1; O(k); O(v); O(x); " .. change .. "; if n > 30 then break end end; O(n)")
  end,
}
print(DUMPON and "collectgarbage('stop')" or ({"", "collectgarbage('generational')", "collectgarbage('param', 'pause', 0)"})[seed % 3 + 1])
print("local DUMPON, DI = " .. tostring(DUMPON) .. ", 0")
print([[
local acc, cnt = {}, 0
local function O(v)
  local tv = type(v)
  if tv == "table" or tv == "function" then v = tv elseif tv == "number" then v = string.format("%.14g:%s", v, math.type(v)) end
  cnt = cnt + 1; acc[#acc+1] = tostring(v)
  if #acc > 64 then acc = {table.concat(acc, ",")}; if #acc[1] > 2000 then print(acc[1]); acc = {} end end
end
local function DV(v)
  local tv = type(v)
  if tv == "string" then return string.format("%q", #v > 20 and v:sub(1, 20) or v) end
  if tv == "number" then return string.format("%.14g:%s", v, math.type(v)) end
  if tv == "boolean" or tv == "nil" then return tostring(v) end
  return tv
end
-- every slot of the frames at levels 3 and 4 (1: DUMP, 2: the metamethod)
local function DUMP(tag)
  if not DUMPON or (DI ~= 1 and DI ~= 2 and DI % 10 ~= 0 and DI < 58) then return end
  for lv = 3, 4 do
    local s = {"D", tag, lv}
    for k = 1, 250 do
      local n, v = debug.getlocal(lv, k)
      if n == nil then break end
      if n ~= "(temporary)" or debug.getinfo(1, "l").currentline < 0 then  -- (stripped)
        s[#s + 1] = n .. "=" .. DV(v)
      end
    end
    O(table.concat(s, " "))
  end
end
local DX = setmetatable({}, {__index = function(t, k) DUMP("dx") return 0 end})
local N, S = 42, "str"
local F = function() return "F" end
local IF = function(t, k) DUMP("if") return "IF:" .. tostring(k) end
local M1 = function(self) return "M1" end
local M2 = function(self) return "M2" end
local log = {}
local function OL(t, n) if type(t) ~= "table" or rawget(getmetatable(t) or {}, "__len") then O(n) else O((n == 0 or rawget(t, n) ~= nil) and rawget(t, n+1) == nil) end end
local function OV(...) O(select("#", ...)) for i = 1, select("#", ...) do O((select(i, ...))) end end
local PAD, unpack = {}, table.unpack
for i = 1, 20 do PAD[i] = i end
local SQ, OLD = {nil, nil, nil, nil, nil, nil, nil, nil}, {{}, {}, {}, {}}
local function E(f) local ok, e = pcall(f); if not ok then O("ERR:" .. tostring(e):gsub("0x%x+", "")) end end
local MT = {
  {__index = nil}, {__index = IF}, {__newindex = function(t, k, v) DUMP("ni") O("NI:" .. tostring(k)); rawset(t, k, v) end},
  {__index = {a = "A", m = M1, n = function(s, i) return i end}}, {__len = function() DUMP("len") return 7 end}, {__newindex = {}} }
]])
print("local function body(t1, t2, t3, t4, c1, c2, c3, i, KS)")
for _ = 1, NST do pick(stmts)() end
print(table.concat(out, "\n"))
print("  return t1, t2, t3, t4, c1, c2, c3")
print("end")
print([[
local t1, t2, t3, t4 = {}, {a = 1}, {1, 2, 3}, setmetatable({}, MT[4])
local c1 = {}; c1.__index = c1; c1.m = M1
local c2 = setmetatable({n = function(s, i) return -i end}, c1); c2.__index = c2
local c3 = setmetatable({}, c2); c3.__index = c3
t1 = setmetatable(t1, c3)
local KS = {"a", "b", "x", 1, 2, 3.0, 2^53, -1, "m", "zz", 0, 1.5, -0.0, 0/0, string.rep("L", 50), math.mininteger, math.maxinteger, "__index"}
for i = 1, 60 do
  DI = i
  local ok, a, b, c, d, e, f, g = pcall(body, t1, t2, t3, t4, c1, c2, c3, i, KS)
  if ok then t1, t2, t3, t4, c1, c2, c3 = a, b, c, d, e, f, g
  else O("ERR:" .. tostring(a):gsub("0x%x+", "")) end
end
print(table.concat(acc, ","), cnt)
]])
