-- tier 2: a function whose callee is inlined gets others at times, too many of them, then
-- always.  Without the callee's code a region would have nothing in registers:
-- there is no other version, and the one that leaves at each call is given up
-- (point t2.ver.giveup: it is entered 10000 times more)
-- decide: entries 7851; deopts 1905;
local function one (x) return x * 2 + 1 end
local function two (x) return x - 3 end
local function three (x) return x // 2, 7 end
local function four (x) return x + 4 end
local function five (x) return x * 0.5 end
local more = {[0] = two, three, four, five}  -- (too many: MAXFNS)
for k = 4, 23 do more[k] = load("return function(x) return x - " .. k .. " end")() end
local function apply (f, x) local y = f(x); return y end
local function call (...t) return (apply(t[1], t[2])) end  -- (vararg: no region, not inlined)
local s = 0
for i = 1, 3000 do s = s + call(one, i) end
for i = 1, 1400 do s = s + call(i % 2 == 0 and one or more[i // 2 % 24], i) end
print(s)
for i = 1, 14000 do s = s + call(i % 2 == 0 and four or more[i // 2 % 24], i) end
print(s)
for i = 1, 50 do s = s + call(one, i) + call(two, i * 0.5) end
print(s, select("#", apply(three, 5)), pcall(call, nil, 1))
