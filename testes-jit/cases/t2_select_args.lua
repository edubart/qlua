-- 'select' with a known number of arguments, also from the '...' of an inlined
-- function, and 'string.sub' in regions: other arguments and functions
-- mutate: t1.lib.sub.str t1.im.sub.id t1.intrs.sel.none t1.intrs.sel.str t1.intrs.sel.hash t1.intrs.sel.int t1.intrs.sel.range t1.intrs.ident
local select, tostring = select, tostring

-- all positions, and results that nobody had yet
local mi, ma = math.mininteger, math.maxinteger
local P = {0, 1, 2, -1, -2, 3, 5, 11, 12, -11, -12, -13, 100, -100, mi, ma, mi + 1, ma - 1}
local function positions (s)
  local h = 0
  for _, i in ipairs(P) do
    h = (h * 31 + #s:sub(i)) % 1000003
    for _, j in ipairs(P) do
      local r = s:sub(i, j)
      h = (h * 31 + #r + (r:byte(1) or 7) + (r:byte(-1) or 7)) % 1000003
    end
  end
  return h
end
for _, s in ipairs {"", "a", "hello world", ("xyz"):rep(30), "\0\1\255"} do
  local h
  for _ = 1, 60 do h = positions(s) end
  print(h)
end
local function fresh (n, s)
  local t, l = {}, 0
  for i = 1, n do
    local r = s .. i
    t[i % 50 + 1] = r:sub(3)
    l = l + #r:sub(2, -2) + #t[i % 50 + 1]
  end
  return l, table.concat(t, ",")
end
print(fresh(20000, "ab")); print(fresh(5000, ("ab"):rep(30)))

-- other arguments and other functions, which come through C
local function sel (n, i, a, b)
  local r, s = nil, 0.5
  for k = 1, n do r = select(i, a, b); s = s + k end
  return tostring(r), s
end
local function sb (n, s, i, j)
  local r, x = nil, 0.5
  for k = 1, n do r = s:sub(i, j); x = x + k end
  return r, x
end
print(sel(3000, 1, "a", "b")); print(sb(3000, "abcdef", 2, 4))
for _, i in ipairs {2, 3, -1, -2, "#", "#x", "2", 2.0} do print(sel(100, i, "a", "b")) end
for _, i in ipairs {0, -3, 2.5, "x", "", {}, mi} do print(i ~= mi and type(i) == "table" or i, pcall(sel, 100, i, "a", "b")) end
print(sel(100, 9, "a", "b")); print(sel(100, ma, "a", "b"))
for _, i in ipairs {2.0, "3", " 2.0 ", -2.0, "0x2", 1e300, 2.5, "x", {}} do
  print(select(2, pcall(sb, 100, "abcdef", i, 4)), select(2, pcall(sb, 100, "abcdef", 2, i)))
end
print(pcall(sb, 100, "abcdef", 2)); print(pcall(sb, 100, 123456, 2, 3))
print(sb(100, setmetatable({}, {__index = {sub = function (_, i, j) return i * j end}}), 2, 3))
local real = string.sub
string.sub = function (s, i, j) return "mine" .. i end
print(sb(100, "abcdef", 2, 4)); string.sub = string.rep
print(sb(100, "ab", 3, "-")); string.sub = string.byte
print(sb(100, "ab", 2, 2)); string.sub = real
print(sb(3000, "abcdef", 2, 4))
