-- table.remove where the last item has several types or is nil: what is stored there does
-- not depend on its type (the asan build stops if a check asks for the type "any")
local function rem (t, n)
  local s = ""
  for i = 1, n do
    local v = table.remove(t)
    s = s .. tostring(v) .. ","
  end
  return s .. #t
end
for w = 1, 12 do
  local a, b = rem({1, 2, 3, [0] = "zero"}, 6), rem({}, 3)
  local c = rem({1, 2.5, "x", {} and true, 4}, 4)
  if w % 4 == 0 then print(a, b, c) end
end
local log = {}
local mt = {__newindex = function (t, k, v) log[#log + 1] = k .. "=" .. tostring(v) end}
for w = 1, 12 do rem(setmetatable({1, "a", 2.5}, mt), 5) end
print(table.concat(log, " "))
