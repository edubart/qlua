-- closures of one function with different library functions in an upvalue: a loop
-- that calls now one, now the other keeps its inlined call
-- decide: compiled 2, rejected 0; entries 20001; deopts 0;
local function mk (f) return function (x) return f(x) end end
local a, b = mk(math.floor), mk(math.ceil)
local function run (q, m)
  local s = 0
  for i = 1, m do s = s + q(i + 0.5) end
  return s
end
local s = 0
for r = 1, 400 do s = s + run(r % 2 == 0 and a or b, 100) end
print(s)
