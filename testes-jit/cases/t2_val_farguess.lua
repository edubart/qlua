-- what type has an item that the table seen by the compiler does not have (yet)?
local function lcs (a, b)  -- rows made from the last one on: they are in the hash part
  local len = {}
  for i = #a + 1, 1, -1 do
    len[i] = {}
    for j = #b + 1, 1, -1 do
      if i > #a or j > #b then len[i][j] = 0
      elseif a[i] == b[j] then len[i][j] = len[i + 1][j + 1] + 1
      else len[i][j] = math.max(len[i + 1][j], len[i][j + 1]) end
    end
  end
  return len[1][1]
end
local a, b = {}, {}
for i = 1, 30 do a[i] = "l" .. i % 7; b[i] = "l" .. i % 5 end
for i = 1, 6 do print(lcs(a, b)) end
b[4] = nil
print(lcs(a, b))
-- of any other type than the first use wants
local function use (t, k, n)
  local s = 0
  for i = 1, n do
    local x = t[k + i]
    if x then s = s + (x.v or 0) end
  end
  return s
end
local t = {}
print(use(t, 100, 50))
for i = 101, 150, 2 do t[i] = {v = i} end
print(use(t, 100, 50), use(t, 90, 50))
t[120] = "x"; print(use(t, 100, 50))
t[130] = 7; print(pcall(use, t, 100, 50))
local function get (t, k) local x = t[k].name return x, x == nil end
for i = 1, 60 do t[i * 1000] = {name = i % 9 > 2 and i or nil} end
for i = 1, 60 do io.write(tostring(get(t, i * 1000)), " ") end print()
print(pcall(get, t, 5))
-- fields that no table had
local function field (t) local r = t.absent; if r then return r[1] end return r end
local ts = {}
for i = 1, 60 do ts[i] = {} end
for i = 1, 50 do field(ts[i]) end
ts[55].absent = {"here"}; ts[56].absent = false; ts[57].absent = "str"
for i = 50, 60 do io.write(tostring(field(ts[i])), " ") end print()
