-- M12 table audit: constructors with more than 2^10 array items (NEWTABLE and
-- SETLIST with EXTRAARG), with a multiple-results tail, '{...}' with many
-- and with nil-holed varargs.
local parts = {}
for n = 1, 4 do
  local items = {}
  for i = 1, ({50, 1100, 2100, 70000})[n] do items[#items+1] = tostring(i % 97) end
  parts[#parts+1] = "local function f" .. n .. "(...) return {" .. table.concat(items, ",") .. ", x = 1, ...} end"
end
parts[#parts+1] = "return f1, f2, f3, f4"
local f1, f2, f3, f4 = assert(load(table.concat(parts, "\n")))()
for rep = 1, 30 do
  for _, f in ipairs({f1, f2, f3, f4}) do
    local t = f(1, 2, nil, 4)
    local s = 0; for i = 1, #t do s = s + (t[i] or 0) end
    print(#t, s, t.x, t[#t])
    t = f(table.unpack({}, 1, 300))
    print(#t, t[#t])
    t = f()
    print(#t)
  end
  collectgarbage("step")
end
local function g(...) local t = {...}; return #t, select("#", ...) end
print(g(table.unpack({}, 1, 5000)))
print(g(table.unpack({1, 2, 3}, 1, 3000)))
