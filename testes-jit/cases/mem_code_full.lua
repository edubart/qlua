-- compiled functions stay alive until the 24 MB of code are full, the last page
-- too; what comes then stays in the interpreter
local keep, s, t = {}, 0, {}
for k = 1, 4000 do t[k] = "s = s + (t.x" .. k % 200 .. " or n)" end
local src = "local n, t = ...; local s = 0; " .. table.concat(t, " ") .. " return s"
for i = 1, 8 do
  keep[i] = assert(load(src))
  s = s + keep[i](i, {x3 = i})
end
for i = 1, 1500 do
  local f = assert(load("local a = ... ; for i = 1, 2 do a = a + i end return a"))
  s = s + f(i); keep[#keep + 1] = f
end
print(s)
