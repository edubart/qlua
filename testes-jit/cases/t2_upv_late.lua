-- A number stored to an upvalue has no register left when the code is made: what
-- is known of an inlined function's upvalue has to be the same as before.
local function mkc (c) return function (d) c = c + d; return c end end
local cnt = mkc(3)
local function f (o)
  local s, k = 0, 1
  pcall(function ()
    for j = 1, 6 do
      s = s % cnt()
      if o then s = k end
    end
  end)
  return s
end
for i = 1, 300 do f(false) end
print(f(true), f(false))
