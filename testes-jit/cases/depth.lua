local C = 0
local function auxy () C=C+1; auxy() end
print(pcall(auxy), C)
local D = 0
local function f(n) D = D + 1; return 1 + f(n) end
print(pcall(f, 1), D)
