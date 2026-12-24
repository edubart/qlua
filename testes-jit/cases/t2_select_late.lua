-- 'select' with other numbers than a hot loop saw, and constants into keys whose value is nil
local function show(...) local r = table.pack(...) for i = 1, r.n do r[i] = type(r[i]) == "table" and "T" or (tostring(r[i]):gsub("^[^:]*:%d+: ", "")) end return table.concat(r, " ") end
local N <const> = 40
local function two(i) return i, i + 1 end
local sel = {
  "r = select(j, i, 2.5)", "r = select(j, i, 7, 9) or 0", "local a, b = select(j, i, 7, 9); r = b", "r = select(j, two(i))", "r = select(300000, i, 7) == nil", "r = select(-2, i, x); x = x + 1", "if j ~= 1 then r = select() end", "r = r + select(-1, i, x)", "r = select(5, i, x)", "r = select(j, x, i); x = x * 0.5",
}
for _, body in ipairs(sel) do
  local out = {}
  for _, late in ipairs { "1", "2", "3", "-1", "-2", "0", "-9", "2^53", "1.0", "1.5", "'1'", "'#'", "'x'", "{}", "nil", "math.mininteger" } do
    local f = load(([[local J, two = ...
      return function(from, n) local r, x = 0, 1.5; for i = from, n do local j = J[i]; BODY end return r, x end]]):gsub("BODY", body), "=f")
    local J = {}
    for i = 1, N do J[i] = 1 end
    f = f(J, two)
    f(1, 30); f(1, 30)
    J[36] = load("return " .. late)()
    out[#out + 1] = late .. ": " .. show(pcall(f, 20, 36)) .. " " .. show(pcall(f, 30, N))
  end
  print(body, table.concat(out, "; "))
end

local mt = {__newindex = function(t, k, v) rawset(t, k, {v}) end}
for _, key in ipairs { "'x'", "K", "print", "true", "'x' .. i % 2" } do
  for _, meta in ipairs { false, mt } do
    local t = {x = 1, x0 = 1, x1 = 1}
    local f = load(([[local t, K = ...; return function(n) local s = 0
      for i = 1, n do local k = KEY; t[k] = 5; s = s + (t[k] == 5 and 1 or 2); t[k] = nil; s = s + (t[k] == nil and 1 or 2) end return s end]]):gsub("KEY", function() return key end))(t, {})
    f(N); f(N); setmetatable(t, meta or nil)
    print(key, not not meta, f(N), t.x, t.x0, t.x1)
  end
end
