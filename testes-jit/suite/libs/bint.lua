-- lua-bint: big integers of fixed width in tables, with every operator as a
-- metamethod.  Its tests, and a few hundred digits of e.
package.path = "../_vendor/bint/?.lua;" .. package.path
dofile "../_vendor/bint/tests.lua"
local bint = require "bint"(1024)
local e = bint.ipow(10, 200)
local term, k = e, 1
while not term:iszero() do term = term // k; e = e + term; k = k + 1 end
print(e, k)
