-- math.fmod of two NaNs of opposite sign: GCC compiles 'fmod' in line (x87) in lmathlib.c, which gives
-- another NaN than libm's function: a region has to call the library function itself
local fmod, nan = math.fmod, 0/0
local function f(n, c, b) local d for i = 1, n do d = fmod(c, b) end return d end
local function g(n, c, b) local d for i = 1, n do d = c % b end return d end
for _, p in ipairs{{nan, nan}, {-nan, nan}, {nan, -nan}, {-nan, -nan}, {nan, 1.5}, {-nan, 1.5},{1.5,nan},{1.5,-nan}, {1.5, 0.0}, {1/0, 1.5}} do
  print(string.format("%a %a : fmod %a  %% %a", p[1], p[2], f(300, p[1], p[2]), g(300, p[1], p[2])))
end
