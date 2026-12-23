-- LuLPeg: LPeg in pure Lua, a compiler of patterns that writes Lua and loads it;
-- LPeg's own test suite
package.path = "../_vendor/lulpeg/?.lua;" .. package.path
arg = {"lulpeg"}
dofile "../_vendor/lulpeg/lpeg_test.lua"
