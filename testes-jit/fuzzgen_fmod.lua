-- random loops with '%' and '//' of floats and integers
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local C = {"1","2","0.5","2.5","0.1","-3.0","360.0","6.283185307179586","1e300","(1/0)","3","7","-2","1e-310","0x1p60","0.0"}
local V = {"a","b","c","d","e","f","i","n","k"}
local function atom() return R(3) == 1 and pick(C) or pick(V) end
local function ex(d)
  if d == 0 then return atom() end
  local o = R(10); local x, y = ex(d - 1), R(2) == 1 and atom() or ex(d - 1)
  if o <= 4 then return "(" .. x .. " % (" .. y .. " + 0.0))"
  elseif o <= 7 then return "(" .. x .. " // " .. (R(3) == 1 and "((" .. pick{"i","n","k"} .. "))" or "(" .. y .. " + 0.0)") .. ")"
  else return "(" .. x .. pick{" + ", " - ", " * "} .. y .. ")" end
end
local p = {}
local function w(s) p[#p + 1] = s end
w "local function sh(x) return x ~= x and 'nan' or math.type(x) == 'integer' and tostring(x) or ('%a'):format(x) end"
w "local function run(a, b, c, d, e, f, n)"
w "  local s, k = 0, 5"
w(("  for i = %s, n do"):format(pick{"1","2","-20"}))
for _ = 1, R(3, 9) do
  local r = R(6)
  if r == 1 then w("    if " .. ex(1) .. pick{" < "," == "," <= "} .. atom() .. " then s = s + 1 end")
  elseif r == 2 then w("    k = (k * 7 + i) % 11 + 1")
  else w("    " .. pick{"a","b","c","d","e","f"} .. " = " .. ex(R(2))) end
end
w "  end"
w "  return sh(a), sh(b), sh(c), sh(d), sh(e), sh(f), s, k end"
local A = {"1.5","-0.0","0.0","-7.25","1e10","2^53","1e-300","100","-3","0.1","1/3","-1e300"}
for _ = 1, 5 do
  local t = {} for i = 1, 6 do t[i] = pick(A) end
  w("print(pcall(run, " .. table.concat(t, ", ") .. ", " .. R(30, 200) .. "))")
end
print(table.concat(p, "\n"))
