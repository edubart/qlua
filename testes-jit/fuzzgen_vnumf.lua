-- fuzzgen_vnumf.lua SEED: loops over fields that hold integers and floats by turns,
-- under two names of the same table now and then
math.randomseed(tonumber(arg[1]) or 1)
local R = math.random
local function pick(t) return t[R(#t)] end
local F, O, L = {"a", "b", "c", "d"}, {"o", "p", "q"}, {"x", "y", "z"}
local function place() return R(3) == 1 and pick(L) or pick(O) .. "." .. pick(F) end
local K = {"0", "1", "0.5", "-0.0", "2", "1.0", "-3", "0.25"}
local function exp(d)
  local r = R(d > 0 and 9 or 4)
  if r <= 3 then return place()
  elseif r == 4 then return pick(K)
  elseif r == 9 then return "-" .. place() end
  return ("(%s %s %s)"):format(exp(d - 1), pick{"+", "-", "*", "+", "/"}, exp(d - 1))
end
local function small(e) return ("(%s) %% 97"):format(e) end
local function stat(d)
  local r = R(d > 0 and 9 or 6)
  if r <= 4 then print(("%s = %s"):format(place(), R(3) == 1 and place() or small(exp(2))))
  elseif r == 5 then print(("%s = %s"):format(place(), pick(K)))
  elseif r == 6 then print(("if mt(%s) == 'integer' then n = n + 1 end"):format(place()))
  elseif r == 7 then print(("%s = t[(i + %d) %% #t + 1]"):format(pick(O), R(0, 3)))
  else
    print(("if %s %s %s then"):format(place(), pick{"<", "<=", "==", "~="}, exp(1)))
    for _ = 1, R(2) do stat(d - 1) end
    if R(2) == 1 then print("else"); stat(d - 1) end
    print("end")
  end
end
print("local mt = math.type\nlocal function show(t) for i = 1, #t do local o = t[i]")
print("print(o.a, o.b, o.c, o.d, mt(o.a), mt(o.b), mt(o.c), mt(o.d)) end end")
print("local function new(n, k) local t = {} for i = 1, n do t[i] = {a = 0, b = i, c = i + k, d = -0.0} end return t end")
for f = 1, 3 do
  print(("local function f%d(t, k)\nlocal n, x, y, z = 0, 0, k, 1.5\nlocal o, p, q = t[1], t[2], t[3]\nfor i = 1, 30 do"):format(f))
  for _ = 1, R(3, 8) do stat(2) end
  print("end\nreturn n, x, y, z\nend")
end
print("for r = 1, 14 do\nlocal t = new(3 + r % 3, r % 4 == 0 and 1 or 0.5)")
print("if r == 9 then t[2].a = (1 << 53) + 1 elseif r == 11 then t[3].b = '5' elseif r == 13 then t[1].c = nil end")
for f = 1, 3 do print(("print(pcall(f%d, t, r %% 5 == 0 and 7 or 0.75)) if r < 11 then show(t) end"):format(f)) end
print("end")
