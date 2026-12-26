-- late fields of a constructor's tables: one that some tables get twice (it was nil
-- and collected before) and others never must not be learned, its name may be freed
local function mk() return {a = 1} end
local g = load("local t = ... t.once = 1 t.once = nil collectgarbage() t.once = 1")
local names = {}
for i = 1, 30 do
  local t = mk()
  if i <= 5 then g(t) else t.z = 1 end
  t.c = i
  if i == 6 then
    g = nil; collectgarbage(); collectgarbage()
    for j = 1, 3000 do names[j] = "other" .. j end
  end
  if i % 5 == 0 then
    local r = {}
    for k, v in pairs(t) do r[#r + 1] = k .. "=" .. v end
    table.sort(r); print(table.concat(r, " "))
  end
end
