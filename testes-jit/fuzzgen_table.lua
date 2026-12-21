-- testes-jit/fuzzgen_table.lua SEED [NSTMTS] > prog.lua
-- Random programs aimed at the TABLE family (ljit_s_table.c): constant-key
-- gets/sets (per-site node caches), the class idiom through __index tables
-- and SELF, metatables swapped and __index/__newindex/__len changed
-- mid-loop, integer/float/string/NaN/long-string keys, array holes, rehash
-- (keys added and removed in bulk), GC steps in every mode, _ENV with a
-- metatable, ipairs loops (the table changed in the body).  Deterministic
-- per seed; every operation's result goes to a
-- log printed at the end, errors included (addresses stripped).  The length
-- operator is reported as "is a border" (the border itself depends on the
-- string hash seed, which stock Lua randomizes per run).
-- Compare with stock: testes-jit/fuzz.sh --gen table --stock --seeds 1..2000.
local seed = tonumber(arg[1]); math.randomseed(seed)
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
local function emit(s) if R(3) == 1 then out[#out+1] = "  " .. s else out[#out+1] = "  E(function() " .. s .. " end)" end end
local stmts = {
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
  function() emit(pick({"collectgarbage('step', 0)", "collectgarbage()", "collectgarbage('step', 1)"})) end,
  function() emit(("rawset(%s, %q, %s)"):format(tab(), pick(KEYS), val())) end,
  function() emit(("O(rawget(%s, %q))"):format(tab(), pick(KEYS))) end,
  function() emit(("%s.m = %s"):format(pick(CV), pick({"M1", "M2", "nil", "1"}))) end,
  function() emit(pick({"O(gv1)", "gv1 = i", "gv2 = {}", "O(gv2)", "gv1 = nil", "O(gv3)", "setmetatable(_ENV, MT[%d])", "O(math.pi)"}):format(R(6))) end,
  function() emit(("%s.%s = %s.%s"):format(tab(), pick(KEYS), tab(), pick(KEYS))) end,
  function() emit(("for k, v in ipairs(%s) do O(k); O(v); if k > %d then break end end"):format(tab(), R(40))) end,
  function() local x = tab(); emit(("for k, v in ipairs(%s) do O(v); %s[k + %d] = %s; if k > 40 then break end end"):format(x, x, R(3) - 1, val())) end,
}
print(({"", "collectgarbage('generational')", "collectgarbage('param', 'pause', 0)"})[seed % 3 + 1])
print([[
local acc, cnt = {}, 0
local function O(v)
  local tv = type(v)
  if tv == "table" or tv == "function" then v = tv elseif tv == "number" then v = string.format("%.14g:%s", v, math.type(v)) end
  cnt = cnt + 1; acc[#acc+1] = tostring(v)
  if #acc > 64 then acc = {table.concat(acc, ",")}; if #acc[1] > 2000 then print(acc[1]); acc = {} end end
end
local N, S = 42, "str"
local F = function() return "F" end
local IF = function(t, k) return "IF:" .. tostring(k) end
local M1 = function(self) return "M1" end
local M2 = function(self) return "M2" end
local log = {}
local function OL(t, n) if type(t) ~= "table" or rawget(getmetatable(t) or {}, "__len") then O(n) else O((n == 0 or rawget(t, n) ~= nil) and rawget(t, n+1) == nil) end end
local function E(f) local ok, e = pcall(f); if not ok then O("ERR:" .. tostring(e):gsub("0x%x+", "")) end end
local MT = {
  {__index = nil}, {__index = IF}, {__newindex = function(t, k, v) O("NI:" .. tostring(k)); rawset(t, k, v) end},
  {__index = {a = "A", m = M1, n = function(s, i) return i end}}, {__len = function() return 7 end}, {__newindex = {}} }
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
  local ok, a, b, c, d, e, f, g = pcall(body, t1, t2, t3, t4, c1, c2, c3, i, KS)
  if ok then t1, t2, t3, t4, c1, c2, c3 = a, b, c, d, e, f, g
  else O("ERR:" .. tostring(a):gsub("0x%x+", "")) end
end
print(table.concat(acc, ","), cnt)
]])
