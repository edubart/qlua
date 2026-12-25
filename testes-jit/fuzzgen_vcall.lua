-- fuzzgen_vcall.lua SEED: the programs of fuzzgen_val.lua with calls of small Lua
-- functions (ljit_r_vcall.h): early returns, several results, tail calls, loops,
-- upvalues, closures over the caller's variables, functions that change
CALLS = true
dofile((arg[0]:match(".*/") or "") .. "fuzzgen_val.lua")
