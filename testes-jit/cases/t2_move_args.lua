-- table.move in a loop, late with other arguments: counts, ranges, types, metatables, another table, itself
local function run(f, X) local ok, r = pcall(f, X) return ok and r or (tostring(r):gsub("^[^:]*:%d+: ", "")) end
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function fresh() return {1, 2, 3, 4, 5, 6} end
local lates = {
  {fresh(), 1, 3, 2}, {fresh(), 2, 5, 1}, {fresh(), 1, 0, 9}, {fresh(), 1, 6, 7}, {fresh(), 1, 6, 9}, {fresh(), 5, 9, 1}, {fresh(), 0, 2, 3}, {fresh(), -1, 2, 1},
  {fresh(), 1, 3, 0}, {fresh(), 1, 3.0, 2}, {fresh(), "1", 3, 2}, {fresh(), 1, 2.5, 2}, {fresh(), 1, nil, 2}, {fresh(), 1, 3, "x"}, {7, 1, 3, 2}, {fresh(), 1, 3, 1, fresh()},
  {fresh(), 1, 3, 4, {}}, {fresh(), 1, 3, 1, {}}, {fresh(), 1, 3, 1, 5}, {fresh(), 1, 3, 1, setmetatable({}, {__newindex = function(t, k, v) rawset(t, k, v * 2) end})},
  {setmetatable({}, {__index = function(_, k) return k * 3 end}), 1, 3, 1, fresh()}, {setmetatable(fresh(), {}), 1, 3, 2}, {fresh(), math.maxinteger - 1, math.maxinteger, 2},
  {fresh(), 1, 3, math.maxinteger}, {fresh(), 1, math.maxinteger, 2}, {{1, nil, 3, nil, 5}, 1, 5, 2}, {{x = 1}, 1, 2, 1, fresh()},
}
for _, call in ipairs {"table.move(a, f, e, t)", "table.move(a, f, e, t, b)", "table.move(a, f, e, t, b, 1)", "table.move(a, f, e)"} do
  local f = load("local many = ...; return function(X) local r for i = 1, #X do local x = X[i]; local a, f, e, t, b = x[1], x[2], x[3], x[4], x[5]; r = " .. call ..
    "; if r ~= a and r ~= b then r = 0 end end return r end", "=f")()
  for i, l in ipairs(lates) do
    local X = {}
    for k = 1, 60 do X[k] = {fresh(), k % 3 + 1, 4, k % 2 + 1, call:find("b") and fresh() or nil} end
    run(f, X); run(f, X)
    local l = {table.unpack(l, 1, 5)}
    if type(l[1]) == "table" and not getmetatable(l[1]) then l[1] = {table.unpack(l[1], 1, 6)}; if i == 27 then l[1] = {x = 1} end end
    if type(l[5]) == "table" and not getmetatable(l[5]) then l[5] = {table.unpack(l[5])} end
    X[60] = l
    deep(12); local r = run(f, X)
    if type(r) == "table" then
      local s = {} for k = 0, 12 do s[#s + 1] = tostring(rawget(r, k)) end
      r = table.concat(s, " ")
    end
    print(call, i, r)
    if call:find(" e%)") and i > 2 then break end
  end
end
