-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
local function loopsum(a, b, c)
  local n, s, last = 0, 0, nil
  for v = a, b, c do n = n + 1; s = s + v; last = v; if n > 50 then break end end
  return n, s, last, math.type(last)
end
local Y = coroutine.yield
local mt = {}
mt.__index = function(t, k) Y("idx"); if k == "m2" then return function(self) return "M2" end end; return k end
mt.__newindex = function(t, k, v) Y("nidx"); rawset(t, k, v) end
for _, e in ipairs{"add","sub","mul","div","mod","pow","unm","idiv",
                   "band","bor","bxor","shl","shr","bnot","concat"} do
  mt["__" .. e] = function(a, b) Y(e); return e end
end
mt.__len = function() Y("len"); return 77 end
mt.__eq = function() Y("eq"); return true end
mt.__lt = function(a, b) Y("lt"); return type(a) == "table" end
mt.__le = function(a, b) Y("le"); return type(b) == "table" end
mt.__call = function(self, a) Y("call"); return a end
mt.__close = function() Y("close") end
local function O() return setmetatable({}, mt) end
local function runco(f, ...)
  local co = coroutine.wrap(f)
  local r = table.pack(co(...))
  local log = {}
  while r[1] ~= "DONE" do log[#log + 1] = tostring(r[1]); r = table.pack(co()) end
  return table.concat(log, ","), table.unpack(r, 2, r.n)
end
case("yield.cmp", function() return runco(function()
  local o, p = O(), O(); local r = {}
  if o == p then r[#r+1] = "eq" end
  if o < p then r[#r+1] = "lt" end
  if o <= p then r[#r+1] = "le" end
  if o < 1 then r[#r+1] = "lti" end
  if o <= 2.0 then r[#r+1] = "lei" end
  if 1 > o then r[#r+1] = "gti" else r[#r+1] = "ngti" end
  if 1 >= o then r[#r+1] = "gei" end
  local x = (o < p) and "T" or "F"
  return "DONE", table.concat(r, " "), x end) end)
