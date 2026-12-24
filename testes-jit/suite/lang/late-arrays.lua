-- Arrays of floats, two names of one table and fields in hot loops where one of
-- them changes late.
local events, setup = dofile "_late.lua"
local late = dofile "../_late.lua"
late({
  "for a = lo, hi, step do s = s + (t[a] or 0) end r[#r + 1] = s", "for a = lo, hi do s = s + t[a] end @ r[#r + 1] = s", "for a = lo, hi do t[a] = t[a] + 0.25; s = s + t[a] * t[a] end r[#r + 1] = s % 1000", "for a = 1, 5, step do s = s + t[a] end r[#r + 1] = s", "for a = 1.0, 3 do s = s + t[a] end r[#r + 1] = s", "for a = 1, 5 do s = s + t[a] @ s = s - t[a] * 0.5 end r[#r + 1] = s", "for a = 1, 4 do t[a] = t[a + 1] * 0.5 + t[a] * 0.5 end t[5] = i / 8 @ r[#r + 1] = t[1]",
  "for a = 1, 2 do for b = 1, 2 do s = s + m[a][b] * m[b][a] end end r[#r + 1] = s", "for a = 1, 2 do local w = m[a] for b = 1, 2 do w[b] = w[b] + 0.5 @ s = s + w[b] end end r[#r + 1] = s", "local w = m[1] w[1], w[2] = w[2], w[1] @ r[#r + 1] = w[1] + m[2][1]", "m[1][2] = i * 0.5 @ r[#r + 1] = m[1][2] + m[2][2]",
  "u.x = u.x + 1; v2.x = v2.x * 2 @ s = u.x + v2.x r[#r + 1] = s % 1024; if s > 1e6 then u.x = 1.0; v2.x = 2.0 end", "local a = i % 2 == 0 and u or v2; a.x = a.x + 0.5 @ r[#r + 1] = u.x - v2.x", "if u.opt then n = n + 1 end if not v2.x then n = n + 10 end r[#r + 1] = n", "u.opt = nil; local q1 = u.opt; u.opt = i @ r[#r + 1] = q1 == nil and u.opt", "local w = u.z; s = s + w.w; w.w = s % 7 @ r[#r + 1] = w.w + u.z.w",
}, events, setup)
