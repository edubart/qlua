-- '#t' inline for a full array and for a table without an array part
-- (LEN in ljit_s_table.c): the last item may be gone (t1.len.present), and the
-- hash part may go on after the array (t1.len.hash), or hold it all
local function len (t, n)
  local s = 0
  for i = 1, n do s = s + #t end
  return s, #t
end
local function three () return {10, 20, 30} end
for r = 1, 5 do
  local t = three()
  print("full", len(t, 4))
  t[3] = nil; print("last gone", len(t, 4))
  t[3] = 30; print("back", len(t, 4))
  t[2] = nil; t[3] = nil; print("two gone", len(t, 4))
  local h = {10, 20, 30, a = 1, b = 2, c = 3}
  print("hash", len(h, 4))
  h.a = nil; h.b = nil; h.c = nil; print("dead keys", len(h, 4))
  h = {10, 20, 30, a = 1, b = nil, c = nil}
  h[4] = 40; h[5] = 50; print("goes on in the hash", len(h, 4))
  local e = {}
  print("empty", len(e, 4))
  e.x = 1; print("no array", len(e, 4))
  e = {x = 1, y = nil}; e[1] = 5; print("all in the hash", len(e, 4))
  print("grown", len({table.unpack({1, 2, 3, 4, 5, 6, 7, 8})}, 4))
  local m = setmetatable(three(), {__len = function () return 7 end})
  print("__len", len(m, 4))
end
