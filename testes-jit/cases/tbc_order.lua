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
local function deep(n) if n == 0 then return 0 end return 1 + deep(n - 1) end
local grow = setmetatable({}, {__index = function(t, k) return deep(3000) + k end,
                               __add = function(a, b) return deep(3000) end,
                               __call = function(self, ...) deep(3000); return select("#", ...) end,
                               __concat = function() deep(3000); return "c" end})
case("tbc.order", function()
  local log = {}
  local function mk(n) return setmetatable({}, {__close = function(_, e) log[#log+1] = n .. tostring(e) end}) end
  local ok, e = pcall(function()
    local a <close> = mk("a"); local b <close> = mk("b"); error("E", 0)
  end)
  do local c <close> = mk("c"); local d <close> = false end
  return table.concat(log, ","), ok, e
end)

