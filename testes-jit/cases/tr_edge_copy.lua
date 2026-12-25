-- regions: the loads and guards of an edge ('fixup' of ljit_r_tr.c).  A
-- register whose slot the target wants in memory is free for another slot
-- of the same edge; when a later guard there fails, the exit must take the
-- slot from memory, not from that register.  Here the pending copy of 'x'
-- (first argument) while the operands of the second are loaded.
local log = {}
local function g(...)
  local x, y = ...
  log[#log + 1] = tostring(x) .. ":" .. tostring(y)
  return 1
end
local function f(n, w, q)
  local x = 0.5
  for i = 1, n do
    x = x + 1.0
    g(0)
    g(x, (x > 60.0 and x * 2.0 * w * q * w or 1.0) * w * q * w * q * w * q *
         w * q * w * q * w * q)
  end
end
for r = 1, 10 do f(100, 1.5, 2.5) end
print(#log, log[#log])
log = {}
f(10, 1.5, "2.5")        -- 'q' is no number: the guard on the edge fails
print(table.concat(log, "\n"))
log = {}
f(10, "1.5", 2.5)
print(table.concat(log, "\n"))
-- an upvalue whose value an edge has in a register only, and another type
local W = {1, 0.5, 3, 2.25, 7, -4.5, 0, 1e3}
do local U1, U2
local function f(n, a, b) local x1, x2, x3, x4, x5, x6, x7, x8, x9, x10 = a
x2 = b
x3 = a
x6 = a
x7 = b
x9 = a
x10 = b
for i = 1, n do
x6 = x3+(x3-2)
x3 = x7
for j = 1, 3 do
x7 = U1*(4.5-x9)
U2 = x3+x7
U1 = x2*x9
end
x7 = 3*(U1+3)
x9 = x9 % 1000
x10 = x10 % 1000
U2 = U2 % 1000
end
return U1, U2, x1, x2, x3, x4, x5, x6, x7, x8, x9, x10 end
for r = 1, 12 do
U1 = W[(r * 4 + 1) % 8 + 1]
print(4, f(r % 3 == 0 and 40 or 7, W[r % 8 + 1], W[(r * 3) % 8 + 1])) end end
