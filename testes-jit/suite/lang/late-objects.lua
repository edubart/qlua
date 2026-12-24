-- Objects, methods and metamethods in hot loops where one of them changes late.
local events, setup = dofile "_late.lua"
local late = dofile "../_late.lua"
late({
  "r[#r + 1] = o:get()", "r[#r + 1] = p:get()", "r[#r + 1] = q:get()", "r[#r + 1] = o:add(1)", "r[#r + 1] = p:add(0.5)", "s = s + q:add(1) @ r[#r + 1] = s", "o:add(1) @ r[#r + 1] = o:get() + o.v", "r[#r + 1] = o:chain():chain():get()", "r[#r + 1] = C.static(i)", "r[#r + 1] = o.k", "r[#r + 1] = p.k .. '' .. q.k", "r[#r + 1] = o.nope", "r[#r + 1] = f.anything", "local m = o.get; r[#r + 1] = m(p)", "local a = i % 3 == 0 and o or i % 3 == 1 and p or q; r[#r + 1] = a:get() + a.k",
  "r[#r + 1] = o + 1", "r[#r + 1] = 1.5 + p", "r[#r + 1] = o + p", "n = o + n @ r[#r + 1] = n", "r[#r + 1] = #o", "r[#r + 1] = o == p", "if o ~= q then r[#r + 1] = i end", "r[#r + 1] = o < p", "if o < p then n = n + 1 else n = n - 1 end r[#r + 1] = n", "r[#r + 1] = -o", "r[#r + 1] = o .. 'x'", "r[#r + 1] = o(i)", "r[#r + 1] = p(1)",
}, events, setup)
