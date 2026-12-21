-- constant loops (compiler sees constants: straight variants)
local t = {}
for rep = 1, 70 do
  local c = 0
  for i = math.maxinteger - 5, math.maxinteger do c = c + 1 end
  for i = math.mininteger, math.mininteger + 5 do c = c + i % 7 end
  for i = math.mininteger + 5, math.mininteger, -1 do c = c + 1 end
  for i = 1, 0 do c = c + 1000 end
  for i = 1.0, 3 do c = c + i end
  for i = 3, 1.5, -0.5 do c = c + i end
  for i = 0.1, 1, 0.1 do c = c + i end
  for i = 1, 3.9 do c = c + i end
  for i = -1, -3.9, -1 do c = c + i end
  for i = 1, math.huge do c = c + 1; if i > 5 then break end end
  for i = 1, 10, math.maxinteger do c = c + 1 end
  for i = -1, -10, math.mininteger do c = c + 1 end
  for i = 1, 2^53 + 10, 2^52 do c = c + 1 end
  local x = 0
  for i = 1, 100 do x = x + i * 0.5; if i == 50 then x = x // 1 end end
  t[rep] = c .. " " .. x
end
print(t[1], t[70])
for rep = 1, 3 do print(pcall(function() for i = 1, 10, 0 do end end)) end
for rep = 1, 3 do print(pcall(function() for i = 1.0, 10, 0.0 do end end)) end
for rep = 1, 3 do print(pcall(function() for i = 1, "a" do end end)) end
for rep = 1, 3 do print(pcall(function() for i = {}, 1 do end end)) end
for rep = 1, 3 do print(pcall(function() for i = 1, 2, {} do end end)) end
