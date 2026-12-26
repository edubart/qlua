-- A table or nil that is tested more than once, in the value compiler: what one test leads
-- to is used after the next one, too ("vsettle"), but not over a store or on the way of a
-- nil.  Results of calls whose slots held numbers of the other type before ("vsaw").
-- string.find by its short way or by the whole function ("luaJ_f_find").
local function use(a) return a.p[1] + a.x end
local function walk(n, k, w)
  if not n then return 0 end
  local s = use(n)
  if s > 5 then s = s - n.x end
  if w then n.x = n.x + 1; n.p = {n.p[1] + 0.5} end
  s = s + n.x + n.p[1]
  if n.l then s = s + n.l.x end
  if k > 0 then s = s + walk(n.l, k - 1, w) + walk(n.r, k - 1, w) end
  if n.l then n.l.x = n.l.x + 1; s = s + n.l.x end
  return s
end
local function tree(d)
  if d == 0 then return nil end
  local t = {p = {d}, x = d}
  if d % 2 == 0 then t.l = tree(d - 1); t.r = tree(d - 2 > 0 and d - 2 or 0) else t.r = tree(d - 1) end
  return t
end
local t = tree(9)
for i = 1, 60 do io.write(walk(t, 12, i % 7 == 0), " ") end print()

local function count(n, r)  -- integers, where floats were
  local d = r * 0.5 - n
  if n == 0 then return d < 0 and 1 or 0 end
  local c = d <= r and 1 or 0
  c = c + count(n - 1, r)
  if n % 3 == 0 then c = c + count(n - 2, d) end
  return c
end
local function mixed(n) if n == 0 then return 0 end return (n % 2 == 0 and 1 or 0.5) + mixed(n - 1) end
for i = 1, 40 do local c = count(9, i / 3) io.write(c, math.type(c), " ") end print()
for i = 1, 40 do local c = mixed(i) io.write(c, math.type(c), " ") end print()

local function find(s, p, i, plain)
  local n = 0
  for j = 1, 80 do
    local a, b, c = s:find(p, i, plain)
    if a then n = n + a * 100 + b + (c and #tostring(c) or 0) else n = n - 1 end
    if s:find(p, 1, true) then n = n + 1 end
  end
  return n
end
for _ = 1, 2 do
  print(find("hello world", "o", 1, true), find("hello world", "o", 6, true), find("a.b", ".", 2, true))
  print(find("hello", "l+", 1), find("hello", "(l)(l)", 1), find("hello", "()ll", 1), find("hello", "", 9, true))
  print(find("hello", "", -1, true), find("hello", "zz", 1, false), find("a+b", "+", 1, true), find("ab", "b$", 1))
end
print(pcall(find, "abc", "[a", 1)) print(pcall(find, "abc", "%", 1)) print(pcall(find, "abc", "b", {}))
print(find("abc", "b", "2", true), find("abc", 1, 1, true))
