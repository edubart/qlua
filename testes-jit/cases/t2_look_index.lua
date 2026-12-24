-- tier 2: what is only tested is absent, but found by '__index'
collectgarbage("stop")
local N = 1500
local meta = {__index = {on = true, link = 1, op = "add"}}
local function fields (es)
  local a, b, c = 0, 0, 0
  for i = 1, N do
    local e = es[i % #es + 1]
    if e.on then a = a + 1 end
    if e.link ~= nil then b = b + 1 end
    if e.op == "add" then c = c + 1 end
  end
  return a, b, c
end
local es = {}
for i = 1, 40 do es[i] = {on = i % 2 == 0, link = i, op = i % 3 == 0 and "add" or "sub"} end
print(fields(es))
for i = 1, 40, 9 do es[i].on = nil; es[i].link = nil; es[i].op = nil end
print(fields(es))
for i = 1, 40 do setmetatable(es[i], meta) end
print(fields(es))
local function items (t, n)
  local a, b = 0, 0
  for i = 1, N do
    local k = i % n + 1
    if t[k] then a = a + 1 end
    if t[k] ~= nil then b = b + 1 end
  end
  return a, b
end
local t = {}
for i = 1, 30 do t[i] = i % 3 == 0 end
print(items(t, 30))
t[7] = nil
print(items(t, 30)); print(items(t, 40))
setmetatable(t, {__index = function (_, k) return k > 32 or k == 7 end})
print(items(t, 30)); print(items(t, 40))
