-- decide: compiled 3, rejected 0; entries 4; deopts 0;
-- A field that holds a function gets another one in a loop: only in a table
-- where methods are looked for ('WATCHED', ljit.h) does the region leave for it.
local function a () end
local function b () return 1 end
local w, n = {cb = b, n = 0}, 0
local function run ()
  for i = 1, 300 do w.cb = (i & 1 == 0) and a or b; w.n = w.n + i end
end
local function name (key)
  for i = 1, 300 do w[key] = (i & 1 == 0) and b or a; w.n = w.n + 1 end
end
for _ = 1, 40 do run(); name("cb") end
print(w.n, w.cb == a, w.cb == b)
