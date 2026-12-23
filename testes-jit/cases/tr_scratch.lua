-- tier 2: more live integers and tables than registers, so that operands, keys,
-- results and tables go through the scratch register, between two stencils
-- (ISCR, ljit_r_tr.c; point t2.scr.value).  C functions are called in between.
local function show(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.14g", t[i]) or tostring(t[i]) end
  print(table.concat(t, " "))
end
local floor, exp, fmod, max, min, ceil = math.floor, math.exp, math.fmod, math.max, math.min, math.ceil

-- arithmetic, constants, shifts, division; all alive to the end
local function ints(n, a, b, c, d, e, f, g)
  local h, i, j = 1, 2, 3
  for q = 1, n do
    a = a + b; b = b ~ c; c = c - d * 3; d = (d << 1) | (q & 1); e = e + a // 7; f = f + b % 11
    g = g ~ (a >> 3); h = h * 5 + c; i = i + (q % 3 == 0 and a or d); j = j + a // (q + 1) - b % (q + 2)
    if h < i then a = a & 0xffffff end
    if j == g then b = b + 1 end
    c = c + max(a, b, q) - min(d, e)
  end
  return a, b, c, d, e, f, g, h, i, j
end
-- keys and values of arrays, rows without a register, float keys, floats of integers
local function arrays(n, p, q, r, s, t, u)
  local a, b, c, d, x, y = 1, 2, 3, 4, 0.5, 0.25
  for i = 1, n do
    local k = i % 8 + 1
    a = a + p[k]; b = b + q[a % 8 + 1]; c = c ~ r[k]; d = d + s[b % 8 + 1]
    p[k] = c & 255; q[k] = a & 127; r[d % 8 + 1] = b & 63; s[k] = i
    x = x * 0.5 + t[k][a % 4 + 1]; y = y + t[b % 8 + 1][k % 4 + 1] * a
    t[k][b % 4 + 1] = x; u.n = u.n + c % 5; u[k * 1.0] = d; d = d + floor(x * 2.5) - ceil(y % 7.5)
    x = x + exp(-(i % 5) * 0.1); y = y % 1000.0 + fmod(a, 7) + u[k]
  end
  return a, b, c, d, x, y, u.n
end
local function make()
  local p, q, r, s, t = {}, {}, {}, {}, {}
  for i = 1, 8 do p[i], q[i], r[i], s[i] = i, i * 2, i * 3, i * 5; t[i] = {i * 0.5, 1.5, 2.5, i + 0.25} end
  return p, q, r, s, t, {n = 1, 0, 0, 0, 0, 0, 0, 0, 0}
end
for r = 1, 6 do show(ints(60, 3, 5, 7, 11, 13, 17, 19)); show(arrays(80, make())) end
-- failures at every place: a slot of another type where the scratch has a value
for at = 1, 60, 7 do
  local function f(n, bad)
    local p, q, r, s, t, u = make()
    local a, b, c, d, e, g = 1, 2, 3, 4, 5, 6
    for i = 1, n do
      if i == at then if bad == 1 then p[3] = 0.5 elseif bad == 2 then t[4] = nil elseif bad == 3 then b = b + 0.0 elseif bad == 4 then q[2] = "9" end end
      a = a + p[i % 8 + 1]; b = b + q[i % 8 + 1] + a % 9; c = c + b // 3; d = d ~ i; e = e + d; g = g + #t[i % 8 + 1]
      u[i % 8 + 1] = e; e = e + u[i % 8 + 1] + r[i % 8 + 1] - s[(i + 1) % 8 + 1]
    end
    return a, b, c, d, e, g
  end
  for bad = 0, 4 do f(60, 0); show(at, bad, pcall(f, 60, bad)) end
end
