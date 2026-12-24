-- fuzzgen_known.lua SEED: random conditions made of small functions that return
-- true, false, nil or something else ('knowntest' in ljit_r_tr.c)
local seed = tonumber(arg and arg[1]) or 1
math.randomseed(seed, 91)
local R = math.random
local out = {}
local function P (s, ...) out[#out + 1] = ... and s:format(...) or s end
local function pick (t) return t[R(#t)] end
local nf = 0
local VAR = {"x", "y", "s % 7", "x + y"}
local function num () return R(3) == 1 and tostring(R(0, 9)) or pick(VAR) end
local function cmp () return num() .. pick{" < ", " <= ", " == ", " ~= ", " > "} .. num() end
local function call ()
  if R(8) == 1 then return pick{"o:has(x)", "M.f(x)", "math.type(y)"} end
  return ("f%d(%s, %s)"):format(R(nf), num(), num())
end
local function cond (d)
  local k = R(8)
  if d > 2 or k < 3 then return nf > 0 and R(3) > 1 and call() or cmp() end
  if k < 5 then return "not (" .. cond(d + 1) .. ")" end
  return "(" .. cond(d + 1) .. pick{" and ", " or "} .. cond(d + 1) .. ")"
end
local function ret ()
  return pick{"true", "false", "nil", "x", "x > y", cond(1), cond(2), "not " .. call(),
              nf > 0 and call() or "y", "x, true", "y == 2, x"}
end
P "local s, M = 0, { f = math.abs, x = 1 }"
P "local o = setmetatable({ lo = 3 }, { __index = { has = function (o, x) return x < o.lo end } })"
nf = 1; P "local function f1 (x, y) return x < y end"
for i = 2, R(4, 7) do
  P("local function f%d (x, y)", i)
  for _ = 1, R(0, 2) do P("  if %s then return %s end", cond(1), ret()) end
  if R(5) > 1 then P("  return %s", ret()) end
  P "end"
  nf = i
end
local lab = 0
local function stat (d)
  local k = R(10)
  if k <= 4 then
    P("if %s then s = s + %d else s = s + x end", cond(0), R(9))
  elseif k == 5 then P("v = %s", cond(0)); P "if v then s = s + 1 elseif v == nil then s = s + 2 end"
  elseif k == 6 then P("v = %s and %s or %s", cond(1), pick{"true", "false", "nil", cond(1)}, num())
    P "if v == true then s = s + 3 elseif v == false then s = s + 4 end"
  elseif k == 7 then lab = lab + 1
    P("do local n = 0; while %s and n < 3 do n = n + 1; x = x + 1; s = s + n end end", call())
  elseif k == 8 then P("do local n = 0; repeat n = n + 1; y = y + 1 until %s or n > 3; s = s + n end", call())
  elseif d < 2 then
    P("if %s then", cond(1)); stat(d + 1); P "else"; stat(d + 1); P "end"
  else P("x = %s and x or y", call()) end
end
P "local function run (n, k)"
P "  local v"
P "  for i = 1, n do"
P("    local x, y = i %% %d, (i * k) %% %d", R(3, 11), R(3, 11))
for _ = 1, R(3, 6) do stat(0) end
P "    s = s % 100003"
P "  end"
P "  return s, v"
P "end"
P("for k = 1, 4 do print(run(%d, k)) end", R(300, 900))
P("print(run(200, %s))", pick{"1.5", "2", "-3", "0.25"})
print((table.concat(out, "\n"):gsub("%%%%", "%%")))
