local A = {m = function(s, i) return s.x + i end, z = 1}
local B = setmetatable({q = 1, w = 2}, {__index = A, u = 1})
local B = setmetatable({r = 1, v = 2}, {__index = B, u = 1})
local M = {__index = B, u = 1}
local os = {} for k = 1, 40 do os[k] = setmetatable({x = k, y = 1}, M) end
local function mut() A.m = nil for k = 1, 9 do A["k"..k] = k end setmetatable(A, {__index = A}) end
local t = {}
local function f(l, g) local s = 0 for i = 1, #l do t[1] = i if i == g then setmetatable(A, {__index = A}) A.m = nil mut() end local o = l[i] s = s + o:m(i) + o:m(2) end return s end
for r = 1, 300 do f(os) end
print(f(os))
print(pcall(f, os, 20))
