-- Library functions called from a region (tm_CALL__lib) while tables are in
-- registers only, and the memory for their result is there at the second try
-- only: the emergency collection must not come from inside the region, where it
-- would free those tables (t1.lib.str.memory; needs the ltests build's 'T')
collectgarbage("stop")
local failnext = T and T.allocfailnext or function () end
local ks, long = {}, ("x"):rep(50)
for i = 1, 40 do ks[i] = "k" .. i end
for _, op in ipairs{
  "tostring(i * 1000 + k)", "string.upper(ks[i])", "string.lower(ks[i])",
  "string.format('%d:%s', i, k)", "string.upper(long)", "table.concat(q)",
  "(i .. ':' .. k)",
} do
  local f = load("local ks, long = ...; return function (t, fail, q, k)" ..
    " local s, x = 0; for i = 1, #t do q[1] = i; q[2] = k;" ..
    " fail(3); local r = t[i]; s = s + r.v; t[i] = false; x = " .. op ..
    "; s = s + r.v + #x end return s end")(ks, long)
  local sum = 0
  for k = 1, 400 do
    local t = {}
    for i = 1, 40 do t[i] = {v = i} end
    sum = sum + f(t, k > 300 and failnext or math.abs, {0, 0}, k)
    if k % 50 == 0 then collectgarbage() end
  end
  print(op, sum)
end
