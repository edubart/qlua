-- tier 2: a function whose callee is inlined gets other callees at times, then
-- always.  Without the callee's code a region would have nothing in registers:
-- there is no other version, and the one that leaves at each call is given up
-- (point t2.ver.giveup: it is entered 14000 times more)
-- decide: entries 4773; deopts 1024;
local function one (x) return x * 2 + 1 end
local function two (x) return x - 3 end
local function three (x) return x // 2, 7 end
local function apply (f, x) local y = f(x); return y end
local function call (...) return (apply(...)) end  -- (vararg: no region, not inlined)
local s = 0
for i = 1, 3000 do s = s + call(one, i) end
for i = 1, 1400 do s = s + call(i % 2 == 0 and one or two, i) end
print(s)
for i = 1, 14000 do s = s + call(i % 2 == 0 and two or three, i) end
print(s)
for i = 1, 50 do s = s + call(one, i) + call(two, i * 0.5) end
print(s, select("#", apply(three, 5)), pcall(call, nil, 1))
