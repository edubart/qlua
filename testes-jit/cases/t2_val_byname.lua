-- t[k] in loops where k is a string in a variable: values of every type, and no
-- such key; what fails: another type, a key that comes later, '__index'
local function get(t, keys, n)
  local s = {}
  for r = 1, n do
    for i = 1, #keys do
      local v = t[keys[i]]
      if v then s[i] = v end
    end
  end
  return s
end
local function show(name, t, keys)
  local s, out = get(t, keys, 30), {}
  for i = 1, #keys do
    out[i] = type(s[i]) == "table" and "t" .. s[i][1] or
             type(s[i]) == "function" and "f" .. s[i](1) or tostring(s[i])
  end
  print(name, table.concat(out, " "))
end
local keys = {"a", "b", "c"}
local function each(name, a, b, c, d)
  local t = {a = a, b = b, c = c}
  show(name, t, keys); show(name .. " again", t, keys)
  t.b = d; show(name .. " other", t, keys)
  t.c = nil; show(name .. " gone", t, keys)
  show(name .. " meta", setmetatable({a = a}, {__index = function (_, k) return k .. "!" end}), keys)
end
each("tables", {1}, {2}, {3}, 5)
each("strings", "x", "y", "z", {4})
each("functions", function (x) return x end, function (x) return x + 1 end, math.abs, "s")
each("booleans", true, false, true, 1)
each("numbers", 1, 2, 3, 4.5)
each("floats", 1.5, 2.5, 3.5, 4)

local function count(words, known)  -- most are not there
  local new, old = 0, 0
  for _, w in ipairs(words) do
    if known[w] == nil then new = new + 1 else old = old + 1 end
  end
  return new, old
end
local words = {}
for i = 1, 200 do words[i] = "w" .. i % 50 end
print(count(words, {})); print(count(words, {})); print(count(words, {w3 = true, w7 = false}))
print(count(words, setmetatable({}, {__index = {w9 = 1}})))
