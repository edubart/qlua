-- An item that one turn of a loop stores and the next one loads stays in a register
-- (ljit_v_loop.c, 'vcarry')
local c = function (f, ...) return coroutine.wrap(f)(...) end
local function pre (a, n, x) for i = 2, n do a[i] = a[i - 1] + a[i] * x end end
local function down (a, n) for i = n, 1, -1 do a[i] = a[i + 1] - a[i] end end
local function off (a, n, w, x) for i = 1, n do a[w + i] = a[w + i - 1] * x + a[w + i + 1] end end
local function row (p, q, n) for i = 2, n do local x = q[i - 1]; if p[i] < x then x = p[i] end; q[i] = x + 1 end return q[n] end
local function two (a, n) for i = 3, n, 2 do a[i] = a[i - 2] + a[i - 1] end end
local function fil (a, n) for i = 2, n do a[i] = a[i - 1] end end
local function brk (a, n, m) local s = 0 for i = 2, n do if a[i - 1] > m then break end a[i] = a[i] + a[i - 1]; s = s + a[i - 1] end return s end
local function alias (a, b, n) for i = 2, n do b[i] = a[i - 1] + b[i - 1] end end
local function cond (a, n, m) for i = 2, n do local x = a[i - 1] + 1; if x > m then a[i] = x end end end
local function rows (m, n, x) for y = 2, #m do local v, u = m[y], m[y - 1] for i = 2, n do v[i] = x * (v[i - 1] + u[i] + v[i + 1]) end end end
local function mk (n, x) local t = {} for i = 1, n do t[i] = i % 7 * x end return t end
for _, x in ipairs { 1, 0.5 } do for r = 1, 6 do
  local a = mk(41, x)
  c(pre, a, 40, x); c(down, a, 40); c(off, a, 9, 20 + r, x); c(two, a, 39); print(table.concat(a, " "))
  local b = mk(41, x); print(c(row, a, b, 40), c(brk, b, 40, 60 * r), c(brk, b, 1, 2)); c(alias, a, b, 40); c(alias, b, b, 41); print(table.concat(b, " "))
  local m = { mk(12, x), mk(12, x), mk(12, x), mk(12, x) }; c(rows, m, 11, x); print(table.concat(m[4], " "))
  b = mk(41, x); c(cond, b, 41, 3 * x); print(table.concat(b, " "))
  c(fil, b, 10 + r); print(table.concat(b, " "))
end end
