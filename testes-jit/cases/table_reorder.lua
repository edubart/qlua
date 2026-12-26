-- A field that is set to nil and stored again after a collection: the tables of a hot function
-- list their fields in the same order as those that it made before ('revive', 'hasdead')
collectgarbage("stop")
local function order (t)
  local r = {}
  for k in next, t do r[#r + 1] = k end
  return table.concat(r, " ")
end
local forms = {
  "local t = {A = 1, B = 2, C = 3, D = 4}; t.B = nil; collectgarbage(); t.B = 5; return t",
  "local u = {}; u.t = {A = 1, B = 2, C = 3, D = 4}; u.t.B = nil; collectgarbage(); u.t.B = 5; return u.t",
  "local t = {A = nil, B = 1, C = 2, D = 3}; collectgarbage(); t.A = 1; return t",
  "local t = {D = 1}; for j = 1, 2 do if j == 2 then t.B = 5 else t = {A = 1, B = 2, C = 3, D = 4}; t.B = nil; collectgarbage() end end return t",
}
local bad = 0
for _, form in ipairs(forms) do
  for i = 1, 60 do
    local f = load((form:gsub("%f[%w]([ABCD])%f[%W]", function (c) return c:lower() .. i end)))
    if i % 2 == 0 then f = load(string.dump(f, true)) end  -- (without names of variables)
    local first, last = order(f())
    for _ = 1, 100 do last = order(f()) end
    if last ~= first then bad = bad + 1 end
  end
end
print(bad)

-- the same after a collection in the constructor, inlined into a loop with all that is called
local form = [[
  local function order (t)
    local r = {}
    for k in next, t do r[#r + 1] = k end
    return table.concat(r, " ")
  end
  local function G () collectgarbage(); return 7 end
  local function f () local t = {A = 1, B = 2, C = G(), D = 4, E = 5}; return t end
  local first, bad = order(f()), 0
  for i = 1, 50 do if order(f()) ~= first then bad = bad + 1 end end
  return bad
]]
bad = 0
for i = 1, 30 do
  local f = load((form:gsub("%f[%w]([ABCDE])%f[%W]", function (c) return c:lower() .. i * c:byte() end)))
  bad = bad + f()
end
print(bad)
