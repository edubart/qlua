-- fuzzgen_fill.lua SEED: arrays that are filled in loops, from 0, 1 or elsewhere on,
-- upwards, downwards, with holes or by '#t + 1', with integers, floats, both, tables,
-- strings, booleans; and read again in sums and products, also over 'ipairs' (ljit_r_val.h)
local seed, R, pick, w, finish, chance, percent = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local function show (v, d)
  if type(v) == "table" then
    if d > 2 then return "T" end
    local s = {"#" .. #v}
    for i = -1, 18 do s[#s + 1] = show(rawget(v, i), d + 1) end
    s[#s + 1] = show(rawget(v, "n"), d + 1)
    return "{" .. table.concat(s, " ") .. "}"
  end
  return math.type(v) == "float" and ("%.14g"):format(v) .. "f" or tostring(v)
end
local function out (...) local t = table.pack(...); for i = 1, t.n do t[i] = show(t[i], 0) end
  print(table.concat(t, " ")) end
local G = {}
]]
local function num (i)
  return pick{i, i .. " * 0.5", "x", "s", "0", "0.0", i .. " * 2", "-" .. i, "x * " .. i, i .. " - 7", "i // 2", "i * i",
    "(i % 3 == 0 and 1.5 or i)", "a[i]", "a[i] + b[i]", "a[i] * b[i]", "a[j] - x", "1 / 4"}
end
local function val (i)
  return percent(75) and num(i) or pick{"{" .. i .. "}", "{n = " .. i .. "}", "'s'", "'k' .. " .. i .. " % 3", "i > 4", "a", "o", "nil", "u"}
end
local function key (i)
  return pick{i, i, i, i .. " + 1", i .. " - 1", "#t + 1", "#t + 1", "#t", i .. " * 2", "k + " .. i, "n - " .. i .. " + 1", i .. " % 5 + 1", "1", "0"}
end
local function range () return pick{"1, n", "0, n", "n, 1, -1", "n, 0, -1", "2, n", "1, n, 2", "k, n", "1, 3"} end
local function body (d)
  for _ = 1, R(1, 4) do
    local c = R(14)
    if c <= 4 then w("t[" .. key("i") .. "] = " .. val("i"))
    elseif c == 5 then w("a[" .. key("i"):gsub("#t", "#a") .. "] = " .. num("i"))
    elseif c == 6 then w("b[i] = " .. num("i"))
    elseif c == 7 then w("s = s " .. pick{"+", "-", "*"} .. " " .. pick{"a[i]", "a[j]", "b[i]", "b[j] * a[i]", "a[i - 1]", "x"})
    elseif c == 8 then w("x = " .. pick{"a[i]", "b[i] * 0.5", "a[j] * b[i]", "x * 0.5", "a[i] * a[i]", "i", "0"})
    elseif c == 9 then w("a[i], a[j] = a[j], a[i]")
    elseif c == 10 then w("if " .. pick{"i > k", "x > 2", "a[i] == 0", "t[i] == nil", "t[i]", "i % 2 == 0", "u == nil"} .. " then")
      w(pick{"t[i] = " .. val("i"), "s = s + 1", "b[i] = a[j]", "u = t[i]"}); if chance(2) then w("else j = i") end w("end")
    elseif c == 11 then w("u = t[" .. key("i") .. "]")
    elseif c == 12 and d < 2 then
      w("for j = " .. range() .. " do"); w("t[" .. key("j") .. "] = " .. val("j"))
      w("s = s + a[j] * " .. num("i")); if chance(2) then body(d + 1) end w("end")
    elseif c == 13 and d < 2 then
      w("for i, v in ipairs(" .. pick{"a", "b", "t"} .. ") do")
      w(pick{"b[i] = v", "s = s + (tonumber(v) or 1)", "if i < 9 then t[#t + 1] = i end", "a[i] = x", "u = v", "t[i] = v"})
      if chance(2) then w("if i > 6 then break end") end w("end")
    elseif c == 14 then w("local r = {}; for q = " .. pick{"0", "1"} .. ", 5 do r[q] = " .. num("i") .. " end; t[" .. key("i") .. "] = r; s = s + r[" .. R(0, 5) .. "]")
    end
  end
end
for f = 1, 3 do
  w("local function f" .. f .. " (a, b, n, k, o, t)")
  w("local s, x, u, j = " .. pick{"0", "0.0", "1"} .. ", " .. pick{"0", "1.5", "-2"} .. ", nil, 1")
  if chance(2) then w("t = " .. pick{"{}", "{}", "{1, 2}", "{n = 1}", "{[0] = 0}"}) end
  w("for i = " .. range() .. " do"); body(0); w("j = i"); w("end")
  w("return s, x, u, t end")
end
for f = 1, 3 do
  w("do local a, b, o, G = {}, {}, {n = 1}, {}")
  w("for i = 0, 18 do a[i] = " .. pick{"i", "i * 0.5", "i % 3 == 0 and i or i * 0.25"} .. "; b[i] = " .. pick{"i - 5", "0.75 * i", "i % 4 == 0 and 2 or -0.5 * i"} .. " end")
  if chance(4) then w("a[0] = nil") end
  w("for turn = 1, " .. R(8, 16) .. " do")
  for _ = 1, R(0, 2) do
    w(("if turn == %d then %s end"):format(R(3, 9), pick{"a[4] = 1.5", "a[3] = 7", "b[5] = 0", "a[6] = nil", "b = {1, 2, 3}", "a[2] = 'z'",
      "a[7] = 1 << 60", "a[1] = -0.0", "setmetatable(a, {__newindex = function (t, k, v) rawset(t, k, 9) end})",
      "setmetatable(G, {__index = function (t, k) return 3 end})", "a = {}", "a[19] = 1", "for i = 1, 18 do a[i] = i end", "for i = 1, 18 do b[i] = i * 0.5 end"}))
  end
  w("out(pcall(f" .. f .. ", a, b, " .. pick{"9", "16", "turn", "12"} .. ", " .. R(1, 4) .. ", o, G)); out(a, b, G)")
  if chance(2) then w("G = {}") end
  w("end end")
end
finish()
