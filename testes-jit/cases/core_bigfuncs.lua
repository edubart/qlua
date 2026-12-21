-- functions with many constants (LOADKX/EXTRAARG), many upvalues, many instructions
local parts = {"local x = ... local s = 0"}
for i = 1, 140000 do parts[#parts+1] = "s = s + " .. (i + 0.5) end
parts[#parts+1] = "local t = {} t.k140000 = 1 return s, x + 1.25, 'str140001', t.k140000"
local f = assert(load(table.concat(parts, "\n")))
for rep = 1, 3 do print(f(rep)) end
-- LOADKX for strings and LOADKX inside a loop
parts = {"local acc = {} local big = {"}
for i = 1, 132000 do parts[#parts+1] = "'k" .. i .. "'," end
parts[#parts+1] = "}"
parts[#parts+1] = "for i = 1, 3 do acc[#acc+1] = 'zz' .. i .. 'lastconst' acc[#acc+1] = 1.5e300 * i end return table.concat(acc, ','), #big, big[132000]"
f = assert(load(table.concat(parts, "\n")))
for rep = 1, 3 do print(f()) end
-- 255 upvalues
local decl, uses = {}, {}
for i = 1, 150 do decl[#decl+1] = "local u" .. i .. " = " .. i end
decl[#decl+1] = "return (function()"
for i = 151, 255 do decl[#decl+1] = "local u" .. i .. " = " .. i .. ".5" end
for i = 1, 255 do uses[#uses+1] = "u" .. i end
local src = "local function outer() " .. table.concat(decl, " ") ..
  " return function(k) local s = 0 for j = 1, k do s = s + " .. table.concat(uses, " + ") ..
  " end u255 = u255 + 1 u1 = u1 * 2 return s, u255, u1 end end)() end return outer()"
local g = assert(load(src))()
for rep = 1, 40 do local a, b = g(rep % 3) if rep % 13 == 0 then print(a, b) end end
-- long jumps: big if/else bodies and a loop around a huge body
parts = {"local n = ... local s = 0 for i = 1, n do if i % 2 == 0 then"}
for i = 1, 12000 do parts[#parts+1] = "s = s + " .. i .. " * i" end
parts[#parts+1] = "else"
for i = 1, 12000 do parts[#parts+1] = "s = s - " .. i end
parts[#parts+1] = "end end return s"
local h = assert(load(table.concat(parts, "\n")))
for rep = 1, 4 do print(h(rep)) end
-- table constructor with many items (SETLIST with EXTRAARG)
parts = {"return {"}
for i = 1, 70000 do parts[#parts+1] = i .. "," end
parts[#parts+1] = "x = 1}"
local c = assert(load(table.concat(parts)))
for rep = 1, 3 do local t = c() print(#t, t[70000], t.x) end
