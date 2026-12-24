-- random loops over many fields and items that the loop stores and loads, so that
-- not all of them get a register
math.randomseed(tonumber(arg[1])); local R=math.random
local function pick(t) return t[R(#t)] end
local n, m = R(2, 9), R(0, 6)
print("local o, p = {}, {}; for i = 1, 12 do o['f' .. i] = i % 3 == 0 and i or i + 0.5; p[i] = i % 4 == 0 and i or i * 0.5 end")
print("local al = " .. pick{"o", "{f1 = 1, f2 = 2.5, f3 = 3}", "setmetatable({}, {__index = o})"})
print("local fs = {}; for i = 1, 90 do fs[i] = math.abs end")
for _ = 1, R(0, 2) do print(("fs[%d] = function () %s end"):format(R(30, 85), pick{"o.f1 = 'x'", "o.f2 = 3", "al.f3 = 9.5", "p[1] = 'y'", "p[2] = nil", "o.f3 = 1.5", "error('e')", "al = o"})) end
print("local function run (n, q)")
local loc = {}
for i = 1, m do loc[i] = "v" .. i; print(("  local v%d = %s"):format(i, pick{"0", "1.5", "2", "0.25"})) end
print(R(3) == 1 and "  for k = 1, 3 do for i = 1, n do" or "  do for i = 1, n do")
local function pl() return R(3) > 1 and pick{"o", "o", "o", "al"} .. ".f" .. R(9) or "p[" .. R(6) .. "]" end
local function val() if #loc > 0 and R(3) == 1 then return pick(loc) end return pick{"i", "1", "0.5", pl(), pl()} end
for _ = 1, n do
  local k = R(8)
  if k <= 5 then local a = pl(); print(("    %s = %s %s %s"):format(a, a, pick{"+", "-", "+"}, val()))
  elseif k == 6 and #loc > 0 then print(("    %s = %s * 0.5 + %s"):format(pick(loc), pick(loc), val()))
  elseif k == 7 then local a = pl(); print(("    if i %% %d == 0 then %s = %s + 1 end"):format(R(2, 9), a, a))
  else print(("    %s = %s + %s * %s"):format(pl(), val(), val(), val())) end
end
if R(2) == 1 then print("    if q then pcall(fs[i], i) end") end
print("  end end")
print("  return " .. (#loc > 0 and table.concat(loc, ", ") or "0"))
print("end")
print([[
local function s (v) if math.type(v) == "float" then return ("%.10g"):format(v) .. "f" end return tostring(v) end
local function dump (...) local r = {...}; for i = 1, select('#', ...) do r[i] = s(r[i]) end
  for i = 1, 9 do r[#r + 1] = s(o['f' .. i]) end; for i = 1, 7 do r[#r + 1] = s(p[i]) end
  print((table.concat(r, " "):gsub("^false.-:%d+: ", ""))) end
local function reset () for i = 1, 12 do o['f' .. i] = i % 3 == 0 and i or i + 0.5; p[i] = i % 4 == 0 and i or i * 0.5 end end
for c = 1, 80 do run(40); if c % 20 == 0 then dump(run(3)) end; reset() end
dump(pcall(run, 85, true)); dump(pcall(run, 50, true)); reset(); dump(pcall(run, 50))]])
