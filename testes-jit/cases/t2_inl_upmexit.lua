-- tier 2 (t2inl): an untyped upvalue read (t2_upm_c, which cannot exit)
-- after the inlined body's last exit.  The lowering used to make an exit
-- for it anyway, which the 'lastx' safety net took for an exit it had
-- missed and rejected the loop ('inlined exit').  Pinned below
-- (decide.sh); every value is printed.
-- decide: inlined: compiled 1,
-- decide: rejected 0 
local U = {}
local T = {}
for i = 1, 100 do T[i] = i end
local function f(t, i) local a = t[i] + 1; local b = U; return a end
local function loop(n)
  local s = 0
  for i = 1, n do s = s + f(T, i) end
  return s
end
print(loop(100), loop(100))
T[50] = nil
setmetatable(T, {__index = function(t, k) U = k; return -k end})
print(loop(100), loop(100), U)
