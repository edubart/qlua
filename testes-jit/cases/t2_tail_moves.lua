-- a tail call's moves: 'b' still is a pending copy of 'a' (an integer) while its register
-- is planned for the float that comes there (killcopies, ljit_r_tr.c; seen by the self-check)
local function g(a, b, c, d, e) return a + b end
local function f(a) local b = a return g(a * 2, a + 0.5, a, a, a) end
local function r(a) local b = a return 1, a, a + 0.5, a, a, a, a, a end
local function loop(n) local s = 0.0 for i = 1, n do s = s + f(i * 3) end return s end
local function loop2(n) local s = 0.0 for i = 1, n do local a, b, c, d, e, f, g, h = r(i * 3) s = s + c + h end return s end
print(loop(3000)) print(loop2(3000))
