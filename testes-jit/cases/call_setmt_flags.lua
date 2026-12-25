-- setmetatable without a C frame looks for '__mode' in the metatable, so that its
-- flags say that there is none; else a loop with the metatable is left once more
-- decide: deopts 0;
local function run (mt, n)
  local s = 0
  for i = 1, n do local p = setmetatable({x = i}, mt); s = s + p.x end
  return s
end
local s = 0
for r = 1, 60 do
  local mt = {__index = {}}
  pcall(setmetatable, {}, 1); setmetatable({}, mt)
  local ok, x = pcall(run, mt, 50)  -- (pcall: not inlined)
  s = s + x
end
print(s)
