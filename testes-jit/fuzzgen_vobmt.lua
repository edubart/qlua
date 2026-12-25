-- fuzzgen_vobmt.lua SEED: the programs of fuzzgen_vobj.lua with objects of two
-- classes: operators, methods, fields that a class has, classes that change
METAS = true
dofile((arg[0]:match(".*/") or "") .. "fuzzgen_vobj.lua")
