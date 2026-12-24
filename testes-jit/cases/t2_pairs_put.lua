-- a small function that stores 'r[k] = v': new items in a loop over 'pairs' do
-- not end its inlining, which the other loop needs ('leaveset')
-- decide: deopts 1; inlined: compiled 3,
collectgarbage("incremental")
local function put (r, k, v) r[k] = v end
local t, a, s = {}, {}, 0
for i = 1, 20 do t["k" .. i] = i end
for i = 1, 200 do a[i] = i end
local function run ()
  local r = {}
  for k, v in pairs(t) do put(r, k, v) end
  for j = 1, 200 do put(a, j, j + s) end
  return r
end
for n = 1, 400 do
  s = n
  local r = run()
  for k, v in pairs(t) do assert(r[k] == v) end
end
print(#a, a[1], a[200])
