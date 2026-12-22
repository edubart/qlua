-- tier 2: SETFIELD into a field that is there with no value leaves its table
-- at the top of its function's frame (T_CITOP, ljit_s_table.c).  In an
-- inlined callee that is a slot of the caller: a temporary, dead, but one
-- that a local set from it may still be waiting for (a copy done late).
-- Here 'a, b, .. = b, c, ..' leaves such copies behind; 'd' came out as the
-- table.  The site has seen tables of two sizes, so that the store is the
-- general one; any number of registers (also run with LUA_JIT_T2REGS=0, 1).
local function put(o, v) o.x = v end
for i = 1, 10 do put({x = 1}, i); put({x = 1, y = 2, z = 3, w = 4, v = 5}, i) end
local function top5(o, n)
  local a, b, c, d, e = 1, 2, 3, 4, 5
  local s = 0
  for i = 1, n do
    put(o, i)
    s = s + o.x + a + b + c + d + e
    a, b, c, d, e = b, c, d, e, a
    put(o, nil)
  end
  return s, a, b, c, d, e
end
for r = 1, 3 do print(r, top5({x = 1, y = 2}, 50 + r)) end
