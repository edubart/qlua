-- numbers of both types loaded as floats ('numload'); late the table has other keys, no such field, a string, an inherited number or another layout
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function what(f, ...) local ok, r = pcall(f, ...) return ok and tostring(r) or (r:gsub("^[^:]*:%d+: attempt to ", "")) end
local meta = {__index = function(_, k) return k == "x" and 100 or 200.5 end}
local lates = {
  function(i) return {x = i, y = 2, 3, i} end, function(i) return {y = 2, x = i, 3, i} end, function(i) return {y = 2, 3} end, function(i) return {y = 2, x = "7", 3, "8"} end, function(i) return {z = i, 3, [3] = 4} end,
  function(i) return setmetatable({y = 2}, meta) end, function(i) return {x = {}, y = 2, 3, {}} end, function(i) return {x = 1 << 62, y = 2, 3, math.maxinteger} end, function(i) return {x = -0.0, y = 0 / 0, 3, 1e300} end,
  function(i) return {x = i, a = 1, b = 2, c = 3, d = 4, e = 5, [2] = i, y = 1} end, function(i) return {} end, function(i) return 5 end, function(i) return {x = false, y = 2, 3, false} end,
  function(i) return {y = 2, z = i} end, function(i) local t = {y = 2, z = i}; t.z = nil; t.x = i return t end, function(i) return {x = i, y = "2", 3, i} end,
}
local bodies = {
  "t.x = t.x + w", "t.x = w - t.x", "t.x = t.x * w", "s = s + t.x", "t[2] = t[2] + w", "t[2] = w * t[2]", "t[k] = t[k] + w", "t[k] = t[k] - w * t.y", "t.x = t.x + 0.5", "t[2] = t[2] * 0.5",
  "local a = t.x; a = a + w; s = s + a", "local a = t[2]; a = w + a; s = s + a", "local a = t.x; a = a + t.y * w; s = s + a", "local a = t.x; a = a + a; s = s + a", "local a = t.x; a = a + i; s = s + a", "local a = w; a = t.x - a; s = s + a",
  "local a = t.x; if i > 2 then a = a + w end s = s + a", "t.x = t.x + w; t.x = t.x - 0.25", "local a = t.x; a = a / w; s = s + a", "local a = t.x; a = 1.5 - a; s = s + a", "s = s + t.y; t.x = t.x + w", "s = s + t.y; t.x = t.x * w; t.y = t.y + w", "t.y = t.y + w; t.x = t.x + w",
  "local b = t.x; if b then t.x = b; local a = t.x; a = a + w; s = s + a end", "t.x = t.x; t.x = t.x + w", "local a = t.x; local b = t.x; b = b + w; s = s + b", "g.x = g.x + w * t.y", "g[2] = g[2] + w; s = s + t[2]",
}
for _, body in ipairs(bodies) do
  local out = {}
  for l, late in ipairs(lates) do
    local f = load("local k, g = ...; return function(T, w) local s = 0.0; for i = 1, #T do local t = T[i]; " .. body .. " end return s end", "=n")(2, {x = 1, 3, 4})
    local T = {}
    for r = 1, 8 do
      for i = 1, 40 do T[i] = {x = (i * 7 + r) % 3 == 0 and i or i + 0.5, y = 1.5, 3, (i * 5 + r) % 3 == 0 and i or i * 0.25} end
      f(T, 0.5)
    end
    T[29] = late(29); T[33] = late(33); deep(12)
    local r = what(f, T, 0.5)
    deep(12)
    local t = T[33]
    out[#out + 1] = r .. "/" .. what(f, T, 2) .. (type(t) == "table" and "/" .. type(t.x) .. "/" .. type(rawget(t, 2)) .. "/" .. (tonumber(rawget(t, "x")) or "") .. "/" .. (tonumber(t[2]) or "") or "")
  end
  print(body, (table.concat(out, " "):gsub("%-?nan", "nan")))
end
