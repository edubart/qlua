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
