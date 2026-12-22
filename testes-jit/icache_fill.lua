-- keep compiled functions alive until the 24 MB of code are full, then go on
local keep, s = {}, 0
local N = tonumber(arg and arg[1]) or 60
local t = {}
for k = 1, 4000 do t[k] = "s = s + (t.x" .. k % 200 .. " or n)" end
local src = "local n, t = ...; local s = 0; " .. table.concat(t, " ") .. " return s"
for i = 1, N do
  local f = assert(load(src)); s = s + f(i, {x3 = i}); keep[i] = f
  if i % 5 == 0 then io.write(i, " ") io.flush() end
end
-- small ones, to fill to the last unit
for i = 1, 3000 do
  local f = assert(load("local a = ... ; for i = 1, 2 do a = a + i end return a"))
  s = s + f(i); keep[#keep + 1] = f
end
print(s)
