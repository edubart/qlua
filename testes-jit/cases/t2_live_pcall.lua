-- An inlined 'pcall': an error in its function goes on in the caller, whose
-- slots are needed also where no other way leads from there to the caller.
local t = {1, 2, 3}
local function sum (t, i)   -- (only an error ends it)
  local s = 0
  while true do s = s + t[i]; i = i + 1 end
end
local function run (n)
  local bad = 0
  for m = 1, n do
    local q = {m, m * 2, (pcall(sum, t, 1))}
    if q[1] ~= m or q[2] ~= m * 2 or q[3] then bad = bad + 1 end
  end
  return bad
end
for r = 1, 10 do print(run(50)) end
-- without debug information, 'y' is needed only where 'pcall' gives false
local src = [[local t, n = ...
local function g (i) return t[i] + 1 end
local bad = 0
for m = 1, n do
  local y = {m, m + 2}
  if pcall(g, m % 5) then y = 1
  elseif type(y) ~= "table" or y[1] ~= m then bad = bad + 1 end
end
return bad]]
print(load(string.dump(load(src), true))(t, 3000))
