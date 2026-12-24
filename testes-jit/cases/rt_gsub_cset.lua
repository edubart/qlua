-- string.gsub with a first item '[set]' on a long subject and a string
-- or number replacement: the set is tabulated once per call (lstrlib.c)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local t = {}
for i = 0, 1023 do t[#t + 1] = string.char((i * 37 + i // 7) % 256) end
local bin = table.concat(t)
local text = string.rep("Lorem ipsum, dolor sit amet. Consectetur-adipiscing; elit]^ \n", 20)
local pats = {"[,.]", "[^%a ]", "[%c%p]", "[a-f]", "[%]^-]", "[^]]", "[a-]", "[%a-z]",
              "[,.]+", "[%s][%u]", "[aeiou]()", "[x]?", "[%d]*", "[\0-\31]", "[\200-\255]"}
case("gsub.cset.text", function (it)
  local r = {}
  for i, p in ipairs(pats) do
    local ok, s, n = pcall(string.gsub, text, p, i % 2 == 0 and "<%0>" or "", it % 5 + 100)
    r[#r + 1] = tostring(ok) .. ":" .. tostring(n) .. ":" .. #tostring(s) .. ":" .. tostring(s):sub(1, 40)
  end
  return table.concat(r, "|")
end)
case("gsub.cset.bin", function ()
  local r = {}
  for _, p in ipairs(pats) do
    local s, n = string.gsub(bin, p, 7)
    r[#r + 1] = n .. ":" .. #s .. ":" .. s:sub(-12):byte(1, -1)
  end
  return table.concat(r, "|")
end)
case("gsub.cset.short", function ()
  return string.gsub("a,b.c", "[,.]", ""), string.gsub(string.rep("x", 255) .. ",", "[,.]", "!")
end)
case("gsub.cset.errors", function ()
  return pcall(string.gsub, text, "[a", ""), pcall(string.gsub, text, "[,]%", ""),
         pcall(string.gsub, text, "[,.]", "%2")
end)
