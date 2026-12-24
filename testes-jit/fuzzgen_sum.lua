-- fuzzgen_sum.lua SEED: loops whose sums start as integers (or are nil at times)
-- and go on as floats, on some ways only (see ST_CVT in ljit_r_tr.c)
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local out = {}
local function p(...) out[#out + 1] = string.format(...) end

p("local function show(...) local t = table.pack(...)")
p("  for i = 1, t.n do t[i] = tostring(t[i]) .. ':' .. tostring(math.type(t[i])) end")
p("  print(table.concat(t, ' ')) end")
p("local fs, is = {}, {}")
p("for i = 1, 60 do fs[i] = (i * %d %% 41) / 8; is[i] = i * %d %% 11 end", R(3, 40), R(3, 10))
p("local function half(x) return x * 0.5 end")

local S = {"s1", "s2", "s3", "s4"}
local START = {"0", "0", "0", "1", "-3", "0.0", "a", "a", "(1 << 53) + 1", "-0.0"}
local function flt()
  return pick{"fs[i]", "fs[i] * 0.5", "x", "(i * 0.25)", "half(x)", "1.5", "fs[is[i] + 1]"}
end
local function num() return R(4) > 1 and flt() or pick{"is[i]", "2", "i", pick(S)} end
local function cond()
  local s = pick(S)
  return pick{
    ("is[i] %s %d"):format(pick{"<", ">", "=="}, R(0, 10)),
    ("%s %s %s"):format(s, pick{"<", ">", "<=", ">=", "==", "~="}, num()),
    ("%s %s %s"):format(num(), pick{"<", ">"}, s),
    ("i %% %d == 0"):format(R(2, 9))}
end
local depth = 0
local function stat(ind)
  local s, k = pick(S), R(20)
  if k <= 7 then p("%s%s = %s %s %s", ind, s, s, pick{"+", "+", "-", "*", "/"}, flt())
  elseif k == 8 then p("%s%s = %s - %s", ind, s, flt(), s)
  elseif k == 9 then
    p("%s%s, %s = %s + %s, %s * %s", ind, s, S[s == "s1" and 2 or 1], s, flt(), S[s == "s1" and 2 or 1], num())
  elseif k == 10 then p("%s%s = %s", ind, s, pick{"0", "0", pick(S), "is[i]", "x"})
  elseif k == 11 then p("%s%s = %s %s %s", ind, s, s, pick{"+", "-", "//", "%"}, pick{"1", "2", "(is[i] + 1)", "3.0"})
  elseif k == 12 then p("%slast = %s", ind, s)
  elseif k == 13 then p("%sif i == %d then log[#log + 1] = tostring(%s) end", ind, R(1, 60), s)
  elseif k == 14 then p("%s%s = %s(%s, x)", ind, s, pick{"math.max", "math.min"}, s)
  elseif k == 15 and depth < 3 then
    depth = depth + 1
    p("%sfor j = 1, %s do", ind, pick{"3", "is[i]", "0"})
    for _ = 1, R(2) do stat(ind .. "  ") end
    if R(3) == 1 then p("%s  if %s then break end", ind, cond()) end
    p("%send", ind); depth = depth - 1
  elseif k == 16 then p("%s%s = -%s", ind, s, s)
  elseif depth < 3 then
    depth = depth + 1
    p("%sif %s then", ind, cond())
    for _ = 1, R(2) do stat(ind .. "  ") end
    if R(2) == 1 then p("%selse", ind); stat(ind .. "  ") end
    p("%send", ind); depth = depth - 1
  end
end

for f = 1, 3 do
  p("local function f%d(a, n)", f)
  p("  local log, last = {}, 0")
  p("  local s1, s2, s3, s4 = %s, %s, %s, %s", pick(START), pick(START), pick(START), pick(START))
  p("  for i = 1, n do")
  p("    local x = fs[i]")
  for _ = 1, R(3, 7) do stat("    ") end
  p("  end")
  p("  return s1, s2, s3, s4, last, table.concat(log, ' ')")
  p("end")
  p("for r = 1, 40 do")
  p("  local a = %s", pick{"0", "r % 7", "r % 5 == 0 and 0.5 or 0", "r < 30 and 0 or (1 << 53) + r"})
  p("  if r %% 8 == 0 then show(f%d(a, 60)) else f%d(a, r %% 11 == 0 and 0 or 60) end", f, f)
  p("end")
  if R(3) == 1 then p("print(pcall(f%d, nil, 60) and 'ok' or 'error')", f) end
end
print(table.concat(out, "\n"))
