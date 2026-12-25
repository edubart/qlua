-- the tables math, string and table replaced by a store of each kind (by name, through
-- _G or another table of the globals, a constant or not), while loops know their functions
local uses = {
  math = {"math.floor(i + 0.5)", "math.max(i, 7)", {floor = function () return 100 end, max = function () return 200 end}},
  string = {"#string.rep('a', 3)", "string.byte('a')", {rep = function () return "xx" end, byte = function () return 7 end}},
  table = {"#table.concat({i, 2})", "#table.pack(i, 2)", {concat = function () return "abcdefg" end, pack = function () return {} end}},
}
local names = {"math", "string", "table"}
local stores = {
  "function (v) NAME = v end", "function (v) G.NAME = v end", "function (v) G[N] = v end",
  "function (v) if v == old then NAME = v else NAME = nil end end", "function (v) if v == old then NAME = v else NAME = 5 end end",
  "function (v) if v == old then NAME = v else G.NAME = nil end end", "function (v) if v == old then NAME = v else G.NAME = 'x' end end",
  "function (v) if v == old then NAME = v else G.NAME = false end end",
}
local function short (ok, v) return ok, ok and v or (v:gsub("^.-:%d+: ", "")) end
for _, name in ipairs(names) do
  local u = uses[name]
  local old = _G[name]
  for _, st in ipairs(stores) do
    local run = load("return function (n) local s = 0 for i = 1, n do s = s + " .. u[1] .. " + " .. u[2] .. " end return s end")()
    local set = load("local G, N, old = ... return " .. st:gsub("NAME", name))(_G, name, old)
    for r = 1, 3 do set(old) run(60) end
    local a = run(60)
    set(u[3]); local ok, b = short(pcall(run, 60)); set(old)
    print(name, a, ok, b, run(60))
    -- in the middle of a loop
    local both = load("local set, new, old = ... return function (n, at) local s = 0 for i = 1, n do if i == at then set(new) end s = s + " .. u[1] .. " end return s end")(set, u[3], old)
    for r = 1, 3 do both(60, 0) end
    ok, b = short(pcall(both, 60, 50)); set(old)
    print(name, ok, b, both(60, 0))
  end
end
