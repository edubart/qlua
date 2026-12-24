-- fields that are integers and floats by turns, read and written after another field of the same table; late no number, nil or another layout
local function class(t) return setmetatable(t or {}, {__index = {x = 7, y = 0.25}, __newindex = function(t, k, v) rawset(t, k, v * 2) end}) end
local layouts = {
  same = function() return {x = 1.5, y = 2} end,
  names = function() return {a = 1, b = 2} end,
  one = function() return {x = 1, b = 2.5} end,
  two = function() return {a = 1, y = 2.5} end,
  ints = function() return {[1] = 1, [2] = 2} end,
  size = function() return {x = 1, y = 2.5, a = 1, b = 2, c = 3} end,
  str = function() return {x = "3", y = "0x10"} end,
  strx = function() return {x = 1, y = "4"} end,
  no = function() return {x = 1, y = false} end,
  gone = function() local t = {x = 1, y = 2} t.y = nil return t end,
  meta = function() local t = {x = 1, y = 2} t.y = nil return class(t) end,
  metax = function() local t = {x = 1, y = 2} t.x = nil return class(t) end,
  class = function() return class() end,
}
local names = {"same", "names", "one", "two", "ints", "size", "str", "strx", "no", "gone", "meta", "metax", "class"}
local bodies = {
  "s = s + t.x + t.y", "s = s + t.x; if i % 7 == 3 then t.x = nil; t.x = i end; s = s + t.x", "t.x = i; s = s + t.y", "s = s + t.x * 2; t.y = i; s = s + t.y",
  "local v = t.x; t.x = 1; t.y = i; s = s + v", "if t.x == 'k' then s = s + 1 end; s = s + t.y", "local v = t.y; if i == LATE then t.y = NEW end; s = s + v + t.y",
  "t.y = t.y + 1; t.y = t.y - 1; s = s + t.y", "local x, y = t.x, t.y; s = s + (x or 1); r = y", "s = s + t.x; t.y = 'k'; r = t.y; t.y = i % 2 == 0 and i or 0.5",
}
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function show(v) return (tostring(v):gsub("^[^:]*:%d+: attempt to perform arithmetic on ", "")) end
for b, body in ipairs(bodies) do
  for _, new in ipairs { "'9'", "nil", "{}", "0.5" } do
    local out = {}
    for k, name in ipairs(names) do
      local f = load("local T = ...; return function(n) local s, r = 0; for i = 1, n do local t = T[i]; " .. body:gsub("LATE", "T.late"):gsub("NEW", new) .. " end return s, r end", "=f")
      local T = {late = 0}
      for i = 1, 40 do T[i] = {x = i % 3 == 0 and i or i + 0.5, y = i % 2 == 0 and i or i / 4} end
      f = f(T)
      f(40); f(40); f(40)
      T[23] = layouts[name](); T[31] = layouts[name](); T.late = 12
      for r = 1, 2 do deep(12); local _, s, v = pcall(f, 40); out[#out + 1] = show(s) .. "/" .. show(v) end
      out[#out + 1] = show(rawget(T[31], "x")) .. "/" .. show(rawget(T[31], "y"))
    end
    print(b, new, (table.concat(out, " "):gsub("0x%x+", "@")))
    if not body:find("NEW") then break end
  end
end
