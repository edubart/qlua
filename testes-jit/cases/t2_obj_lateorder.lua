-- the order of new keys where two ways, or two turns, set them in another order
collectgarbage("stop")
local function dump (t)
  local s = ""
  for k in pairs(t) do s = s .. k end
  return s
end
-- the same function twice: once run without the JIT's regions, as it ran once only
local src = [[
local dump, n = ...
local out = {}
for i = 1, n do
  local t
  if i % 2 == 0 then t = {}; t.A = i; t.B = 2 else t = {}; t.B = i; t.A = 3 end
  local v = {}; v.A = 1; v.B = 2
  for j = 1, i % 5 do
    local u = {}; u.B = v.A + 1; u.A = v.B
    v = u
  end
  if i > n - 10 then out[#out + 1] = dump(t) .. dump(v) end
end
return table.concat(out, " ")]]
for _, a in ipairs{"a", "b", "c", "d"} do
  for _, b in ipairs{"q", "r", "x", "y"} do
    local f = src:gsub("[AB]%f[%W]", {A = a, B = b})
    print(a, b, load(f)(dump, 300) == load(f)(dump, 10))
  end
end
