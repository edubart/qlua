-- Templates of tostring (x), string.char (x), next (t) and strings compared with
-- '<': each guard, in hot loops
local setmt = debug.setmetatable
local char = string.char
local function text (v, n) local r for i = 1, n do r = tostring(v) end return r end
local function chr (v, n) local r for i = 1, n do r = char(v) end return r end
local function first (t, n) local r for i = 1, n do r = next(t) end return r end
local function deep (n) if n > 0 then deep(n - 1) end return n end
local function try (f, ...)
  for i = 1, 3 do
    deep(8)  -- (an error frees the CallInfos that the templates need)
    local ok, r = pcall(f, ...)
    if i == 3 then print(ok, r, ok and math.type(r)) end
  end
end

for _, v in ipairs {"a", "", ("x"):rep(50), true, false, 7, -7.5, 1e15, 2^53, math.mininteger} do
  try(text, v, 100)
end
print(rawequal(text("ab", 9), "ab"), (text({}, 9):gsub("%f[%w]0[x0]%x%x%x%x+", "")), text(nil, 9), text(print, 9) == tostring(print))
print((pcall(function () for i = 1, 9 do local s = tostring() end end)))

-- '__tostring' of basic types, there from the start and put there later
local smt = getmetatable("")
for _, v in ipairs {"a", true, 7, 2.5, print} do
  local old = getmetatable(v)
  local mt = {__index = smt.__index}
  setmt(v, mt); print(#text(v, 60) == #tostring(v))  -- one without the field
  mt.__tostring = function (x) return "<" .. type(x) .. ">" end
  print(#text(v, 60), type(text(v, 60)))  -- ('print' would ask for it again)
  setmt(v, old); print(#text(v, 60) == #tostring(v))
end
setmt(nil, {__tostring = function () return "none" end}); print(text(nil, 60)); setmt(nil, nil)
setmt("", nil); local plain = text("a", 60); setmt("", smt); print(plain)

for _, v in ipairs {65, 0, 255, 127, 66.0, "67"} do print(#chr(v, 60), chr(v, 60):byte()) end
for _, v in ipairs {256, -1, math.mininteger, 65.5, 65 * 5e-324, "x", true} do try(chr, v, 60) end
local all = {} for i = 0, 255 do all[#all + 1] = char(i) end  -- (each one is new)
print(#table.concat(all), table.concat(all):byte(1, 256) == 0)

for n = 1, 12 do  -- (up to 8 at once)
  local s for i = 1, 60 do s = char(table.unpack({200, 0, 97, 98, 99, 1, 2, 3, 4, 5, 6, 7}, 1, n)) end
  print(#s, s:byte(1, -1))
end
print(#char(), pcall(char, 65, 256), pcall(char, 65, -1))

-- others of the same names
local function other (tostring, v, n) local r for i = 1, n do r = tostring(v) end return r end
local function other2 (char, v, n) local r for i = 1, n do r = char(v) end return r end
print(other(tostring, "abc", 60), other(string.len, "abc", 60), other(math.abs, -5, 60), other(type, nil, 60))
print(other2(char, 65, 60), other2(math.abs, 65, 60), other2(string.len, 65, 60))

-- both are GC points, as in the library
for name, f in pairs {tostring = function (i) local s = tostring(i % 2 == 0) return s end,
                      number = function (i) local s = tostring(7) return s end,
                      char = function (i) local s = char(66) return s end} do
  local t, seen = {}, false
  collectgarbage()
  setmetatable({}, {__gc = function () seen = true end})
  local inside = false
  for i = 1, 200000 do t[i] = i; f(i); inside = inside or seen end
  if not inside then print(name, "no collection inside") end
end

for _, t in ipairs {{1, 2}, {false}, {nil, 5}, {nil, nil, 7, x = 1}, {x = 1}, {}, {nil, nil}} do
  print(first(t, 60), select("#", first(t, 60)))
end
local t = {1, 2}; t[1] = nil; print(first(t, 60)); t[2] = nil; print(first(t, 60))
local k, v; for i = 1, 60 do k, v = next({"one", 2}) end print(k, v)

local s = {"", "\0", "\0\0", "\0a", "a", "a\0", "a\0b", "ab", "b", "\127", "\128", "\255",
           "abcdefgh", "abcdefgi", "abcdefghi", ("a"):rep(50), ("a"):rep(50) .. "\200"}
local out = {}
for round = 1, 3 do
  for i = 1, #s do
    for j = 1, #s do
      local a, b = s[i], s[j]
      out[#out + 1] = (a < b and "<" or "-") .. (a <= b and "=" or "-") .. (a > "a" and ">" or "-")
    end
  end
end
print(table.concat(out))
