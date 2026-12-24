-- thousands of loops in one function: compiling them all would take
-- seconds (each looks at the whole function), so the last ones stay in tier 1
-- decide: compiled 1777, rejected 925;
local t = {}
for i = 1, 2700 do t[i] = "for i = 1, 3 do s = s + i end" end
local f = assert(load("local s = ...; " .. table.concat(t, " ") .. " return s"))
for i = 1, 3 do print(f(i)) end
