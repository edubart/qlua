-- fuzzgen_opt.lua SEED: variables that are nil in some turns of a loop, else integers,
-- floats or tables; tests of them, copies, results of inlined functions (ljit_r_val.h)
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local OUT = {}
local function show (v)
  if type(v) == "table" then return "{" .. tostring(rawget(v, "n")) .. " " .. tostring(v[1]) .. "}" end
  return math.type(v) == "float" and ("%.14g"):format(v) .. "f" or tostring(v)
end
local function out (...) local t = table.pack(...); for i = 1, t.n do t[i] = show(t[i]) end
  print(table.concat(t, " ")) end
local function same (v) return v end
local function some (v, c) if c then return v end return nil end
local G
]]
-- p, q: integers; f, g: floats; t, u: tables; each may be nil
local kind = {p = 1, q = 1, f = 2, g = 2, t = 3, u = 3}
local names = {"p", "q", "f", "g", "t", "u"}
local same = {{"p", "q"}, {"f", "g"}, {"t", "u"}}
local function cond (i)
  return pick{i .. " % " .. R(2, 7) .. " == " .. R(0, 1), "a[" .. i .. "] > " .. pick{"0.5", "0.8", "0.2"}, i .. " > k",
    i .. " == k", "c % 3 == 1", "b[" .. i .. "] < 4"}
end
local function value (k, i)
  if percent(12) then return "nil" end
  if percent(20) then return pick(same[k]) end
  if percent(8) then return "some(" .. pick(same[k]) .. ", " .. cond(i) .. ")" end
  if percent(5) then return "same(" .. pick(same[k]) .. ")" end
  if k == 1 then return pick{i, "b[" .. i .. "]", "c", i .. " * 2", "7"} end
  if k == 2 then return pick{"a[" .. i .. "]", "s", i .. " * 0.5", "a[" .. i .. "] * 3", "1.5"} end
  return pick{"o", "r", "o", "{n = " .. i .. ", " .. i .. "}"}
end
local function use (n, i)
  local k = kind[n]
  if k == 1 then return pick{"c = c + " .. n, "s = s + a[" .. n .. " % 9 + 1]", "c = c ~ " .. n, "s = s + " .. n .. " * 0.5"} end
  if k == 2 then return pick{"s = s + " .. n, "s = s * 0.5 + " .. n, "if " .. n .. " < s then c = c + 1 end"} end
  return pick{"c = c + " .. n .. ".n", n .. ".n = " .. n .. ".n + 1", "s = s + " .. n .. "[1]", n .. "[1] = " .. i,
    "for h = 1, 3 do s = s + " .. n .. "[1] * h end"}
end
local body
local function stat (d, i)
  local c, n = R(15), pick(names)
  if c <= 3 then w("if " .. cond(i) .. " then " .. n .. " = " .. value(kind[n], i) .. " end")
  elseif c <= 6 then w("if " .. pick{n, n .. " ~= nil", n .. " and " .. cond(i)} .. " then " .. use(n, i))
    if chance(3) then w(n .. " = " .. value(kind[n], i)) end
    if chance(3) then w("else " .. pick{n .. " = " .. value(kind[n], i), "c = c + 1", "s = s - 1"}) end
    w("end")
  elseif c == 7 then w("if " .. pick{"not " .. n, n .. " == nil"} .. " then " .. n .. " = " .. value(kind[n], i) .. " end")
  elseif c == 8 then w("if " .. pick{"not " .. n, n .. " == nil"} .. " then c = c + 1 else " .. use(n, i) .. " end")
  elseif c == 9 then w(n .. " = " .. value(kind[n], i))
  elseif c == 10 then local m = pick(names); w("if " .. n .. " and " .. m .. " then " .. use(n, i) .. " " .. use(m, i) .. " end")
  elseif c == 11 then local m = pick(same[kind[n]]); w("if " .. n .. " == " .. m .. " then c = c + 1 end")
  elseif c == 12 then w("do local x = " .. n .. " or " .. pick{"false", "0", "o"} .. "; c = c + (x and 1 or 2) end")
  elseif c == 13 then w(pick{"G = " .. n, "o.z = not " .. n, "local y = " .. n .. "; if y then " .. use(n, i) .. " end; G = y"})
  elseif c == 14 and percent(30) then w("if " .. n .. " and " .. cond(i) .. " and i > 20 then break end")
  elseif d < 2 then
    local j = d == 0 and "j" or "l"
    w("for " .. j .. " = 1, " .. pick{"3", "9", "k"} .. " do"); body(d + 1, j); w("end")
  end
end
function body (d, i) for _ = 1, R(2, 4) do stat(d, i) end end
for f = 1, 3 do
  w("local function f" .. f .. " (a, b, n, k, o, r, p, f, t)")
  w("local c, s, q, g, u = 0, 0.5, " .. pick{"nil", "nil", "3"} .. ", " .. pick{"nil", "0.25"} .. ", " .. pick{"nil", "o"})
  local loop = R(3)
  if loop == 1 then w("local i = 0; while i < n do i = i + 1") else w("for i = 1, n do") end
  body(0, "i"); w("end")
  w("return c, s, p, q, f, g, t, u end")
end
w [[
for it = 1, 24 do
  local a, b = {}, {}
  for i = 1, 40 do a[i] = (i * 7919 * it % 101) / 101; b[i] = i * it % 11 end
  for k, f in ipairs{f1, f2, f3} do
    out(it, k, pcall(f, a, b, 30 + it % 3, it % 9 + 1, {n = 0, 1}, {n = 5, 2.5}, it % 4 == 1 and it or nil,
      it % 5 == 2 and 0.75 or nil, it % 3 == 0 and {n = 9, 3} or nil))
  end
end
]]
finish()
