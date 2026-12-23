-- Big code: many constants, registers, upvalues, jumps, nested functions,
-- line numbers far away; the instructions with extra arguments.
local L = dofile "../_lib.lua"
local p, try, case = L.p, L.try, L.case
local function rep(n, f, sep) local t = {} for i = 1, n do t[i] = f(i) end return table.concat(t, sep or "\n") end
local function run(name, src, ...) local f, e = load(src, "=" .. name); if not f then print(name, e) return end print(name, L.show(pcall(f, ...))) end
-- constants beyond the 256 that an instruction can name: every kind of use
local pre = "local a = ...; local t = {" .. rep(300, function(i) return "k" .. i .. " = " .. i .. ".5" end, ", ") .. "}\nlocal s = 0 for r = 1, 3 do\n"
run("constk", pre .. rep(300, function(i) return ("s = s + t.k%d * %d.25; t.k%d = t.k%d - %d; if s == 'z%d' then s = 0 end"):format(i, i, i, i, i + 1000, i) end) .. "\nend return s, t.k300, a", 1)
run("constops", "local a = ... local s = 0 " .. rep(300, function(i) return "s = s + " .. i .. ".125" end, " ") .. " " .. rep(100, function(i) return ("s = (s // %d.5 + a %% %d %s %d)"):format(i + 1000, i + 70000, ({"-", "*", "+"})[i % 3 + 1], i + 700) end, " ") .. " return s, a & 123456789, a | 99999, a ~ 70000, a << 3, 1000000 // a, a == 98765, a < 100000, a >= 100000, -a", 77)
run("bigints", "local a = ... return a + 65535, a + 65536, a - 65536, a + 131071, a + 131072, a == 65536, a < 65535, a > -65536, a * 1e5, ({[65536] = 1})[65536], ({[a] = 2})[5]", 5)
run("selfk", "local t = {} " .. rep(300, function(i) return "function t:m" .. i .. "(x) return x + " .. i .. " end" end, " ") .. " local s = 0 for r = 1, 3 do " .. rep(300, function(i) return "s = s + t:m" .. i .. "(r)" end, " ") .. " end return s")
run("globals", rep(300, function(i) return "G" .. i .. " = " .. i end, " ") .. " local s = 0 for r = 1, 3 do " .. rep(300, function(i) return "s = s + G" .. i .. "; G" .. i .. " = r" end, " ") .. " end return s")
for i = 1, 300 do _G["G" .. i] = nil end
-- registers
run("regs", "local " .. rep(195, function(i) return "v" .. i end, ", ") .. " = " .. rep(195, tostring, ", ") .. " local s = 0 for r = 1, 5 do " .. rep(195, function(i) return ("s = s + v%d; v%d = v%d + r"):format(i, i, (i * 7) % 195 + 1) end, " ") .. " end return s, v1, v195")
run("regs2", "local function f(...) return select('#', ...) end return f(" .. rep(240, tostring, ", ") .. "), #{" .. rep(240, function(i) return "f(" .. i .. ")" end, ", ") .. "}")
run("concat", "local a, b = ... return " .. rep(100, function(i) return i % 2 == 0 and "a" or "b" end, " .. ") .. " .. 'end'", "x", 1)
run("nested", "local a = ... return " .. ("(a + "):rep(100) .. "1" .. (")"):rep(100), 2)
run("nested2", "local a = ... return " .. ("(a + "):rep(90) .. "1" .. (")"):rep(90), 2)
run("andor", "local a, b = ... return " .. rep(150, function(i) return i % 3 == 0 and "(a and " .. i .. ")" or i % 3 == 1 and "b" or "not a" end, " or "), true, false)
-- upvalues
run("upvals", rep(100, function(i) return "local u" .. i .. " = " .. i end, " ") .. " local function f() " .. rep(100, function(i) return "u" .. i .. " = u" .. i .. " + u" .. (101 - i) end, " ") .. " return function() u1 = u1 + u100 return u1, u100, u50 end end local g for r = 1, 5 do g = f() end return g()")
-- jumps over much code; loops whose body is long
run("longloop", "local s, t = 0, {} for i = 1, 20 do if i % 2 == 0 then " .. rep(400, function(i) return "s = s + i * " .. i % 100 end, " ") .. " else " .. rep(400, function(i) return "t[" .. i % 100 .. "] = s" end, " ") .. " end end return s, t[1], #t")
run("longwhile", "local i, s = 0, 0 while i < 50 do i = i + 1 " .. rep(300, function(k) return "if i == " .. k .. " then s = s + " .. k .. " goto next elseif i > 1000 then break end" end, " ") .. " ::next:: end return i, s")
run("chain", "local a, r = ... for i = 1, 200 do " .. rep(200, function(i) return (i == 1 and "if" or "elseif") .. " i == " .. i .. " then r = (r or 0) * 3 % 1009 + i" end, " ") .. " end end return r")
-- functions in functions, lines far apart, an error at each distance
local deep = "return n" for i = 1, 60 do deep = "local function f" .. i .. "(n) " .. deep .. " + " .. i .. " end return f" .. i .. "(n)" end
run("funcs", "local n = ... " .. deep:gsub("%(n%) %+", "(n) +"), 1)
for _, n in ipairs{1, 100, 127, 128, 129, 255, 256, 300, 70000} do run("line" .. n, "local x = 1" .. ("\n"):rep(n) .. "x = x + nil") end
run("lines", "local t = {}\n" .. rep(300, function(i) return "t[" .. i .. "] = debug.getinfo(1, 'l').currentline" end, "\n\n") .. "\nlocal s = 0 for i, l in ipairs(t) do s = s + i * l end return s, t[300]")
-- the 300th closure of a function; many functions made in a loop
run("protos", "local t = {} " .. rep(300, function(i) return "t[" .. i .. "] = function(x) return x * " .. i .. " end" end, " ") .. " local s = 0 for i = 1, 300 do s = s + t[i](i) end return s")
case("loads", function(i) local s = 0 for k = 1, 20 do s = s + load("local a = ... for i = 1, 5 do a = a + " .. k .. " end return a")(i % 2) end return s end)
-- tables with big constructors of records, long strings, deep data
run("records", "local t = {" .. rep(500, function(i) return ("{id = %d, name = 'n%d', tags = {%d, %d}, [%d] = true}"):format(i, i, i, i * 2, i) end, ",\n") .. "} local s = 0 for i, r in ipairs(t) do s = s + r.id + #r.name + r.tags[2] + (r[i] and 1 or 0) end return #t, s")
local big = ("0123456789abcdef"):rep(5000); p(#big, big == ("0123456789abcdef"):rep(5000), load("return '" .. big .. "'")() == big, #load("return [[" .. big .. "]]")())
