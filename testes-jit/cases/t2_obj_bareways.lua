-- objects whose constructor stored nil meet others, on two ways and in turns of a loop: the
-- key that comes back is listed last
collectgarbage("stop")
local function dump (t)
  local s = ""
  for k in next, t do s = s .. k end
  return s
end
local src = [[
local dump, n = ...
local out = {}
local function mk (a, b) return {A = a, C = b} end
for i = 1, n do
  local t
  if i % 2 == 0 then
    if i % 4 == 0 then t = mk(nil, 3) else t = mk(nil, i) end
    t.A = 1
  else t = mk(1, i) end
  local v = mk(1, i)
  for j = 1, i % 3 do
    if j % 2 == 0 then v = mk(nil, 3) else v = mk(nil, i) end
    v.A = j
  end
  if i > n - 12 then out[#out + 1] = dump(t) .. dump(v) end
end
return table.concat(out, " ")]]
for _, a in ipairs{"a", "b", "d"} do
  for _, c in ipairs{"c", "q", "r"} do
    local f = src:gsub("[AC]%f[%W]", {A = a, C = c})
    print(a, c, load(f)(dump, 600) == load(f)(dump, 12))
  end
end
