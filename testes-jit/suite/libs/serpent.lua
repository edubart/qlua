-- Serpent: a serializer that writes Lua, loaded again
package.path = "../_vendor/serpent/?.lua;" .. package.path
local serpent = require "serpent"
local b = {text = "ha'ns", ["co\nl or"] = 'bl"ue', str = "\"\n'\\\0"}
local a = {x = 1, [true] = {b}, [false] = 2, ["true"] = "some value", list = {"a", nil, nil, [9] = "i", "f", [5] = "g",
  [7] = {}, ["3"] = 33, [-1] = -1, [1.2] = 1.2}, ["label 2"] = b, huge = -math.huge, [math.huge] = math.pi,
  min = math.mininteger, f = 1e100, z = -0.0, nested = {{{{}, 1}, 2}, 3}}
a.self = a
a.list.up = a.list
for _, opt in ipairs{{}, {indent = "  "}, {compact = true}, {nocode = true, sparse = false}, {maxlevel = 2},
    {name = "t", indent = "\t", sparse = true}, {numformat = "%.3g"}, {keyignore = {x = true, list = true}}} do
  opt.comment = false
  opt.sortkeys = true
  for _, k in ipairs{"dump", "line", "block"} do print(k, serpent[k](a, opt)) end
end
local ok, copy = serpent.load(serpent.dump(a, {sortkeys = true}), {safe = false})
print(ok, copy.self == copy, copy.list.up == copy.list, copy["label 2"] == copy[true][1], copy["label 2"].str == b.str)
print(serpent.load("os.exit(1)"))
local big = {}
for i = 1, 2000 do big[i] = i % 3 == 0 and {i, tostring(i)} or i / 4 end
local s = serpent.dump(big, {sortkeys = true})
ok, copy = serpent.load(s)
print(#s, ok, #copy, serpent.dump(copy, {sortkeys = true}) == s)
