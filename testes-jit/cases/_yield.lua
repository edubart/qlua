-- shared by the yield_* cases: 'Y' (coroutine.yield), 'O' (an object whose
-- metamethods all yield their names), 'runco' (runs f in a coroutine to its
-- end; the values yielded, joined, then its results)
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
return Y, O, runco
