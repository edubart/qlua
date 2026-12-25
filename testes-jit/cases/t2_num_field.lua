-- A field that is an integer or a float by turns, read and then written: the
-- store knows its place from the load, unless something else came in between.
local function add (l, x, f)
  for i = 1, #l do
    local o = l[i]
    o.n = o.n + x
    o.k = o.k + i
    if f then f(o) end
    o.n = o.n * 2
  end
end
local l = {}
for i = 1, 16 do l[i] = { n = i % 3 == 0 and i or i + 0.5, k = i } end
for r = 1, 200 do
  for i = 1, #l do local o = l[i]; o.n = r % 2 == 0 and i or i + 0.25 end
  add(l, r % 3 == 0 and 1 or 0.5, nil)
end
local function show ()
  for i = 1, #l do io.write(tostring(l[i].n), ":", tostring(l[i].k), " ") end
  print()
end
show()
local fs = {
  function (o) end,
  function (o) o.a, o.b, o.c, o.d, o.e = 1, 2, 3, 4, 5 end,  -- its nodes move
  function (o) o.k = 7 end,
  function (o) o.n = nil; o.n = 3 end,
  function (o) o.n = "4" end,
  function (o)
    o.n = nil
    setmetatable(o, { __index = { n = 1.5 }, __newindex = function (t, k, v)
      rawset(t, k, v + 100) end })
  end,
}
for _, f in ipairs(fs) do
  for r = 1, 40 do add(l, 1, f) end
  for i = 1, #l do l[i].n = i; end
  add(l, 0.5, f)
  show()
end
