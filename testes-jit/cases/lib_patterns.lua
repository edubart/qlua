-- find, match, gmatch and gsub with random patterns on random texts, results
-- and errors: a loop skips the places where the first item of the pattern
-- cannot match (nextplace, ljit_match.h)
math.randomseed(7)
local r = math.random
local items = {"a", "b", " ", "%a", "%s", "%d", "%W", "[ab]", "[^a]", "[%s,]", "[]]", "[^]a]", "[a-c]", ".", "%.", "%%", "%(", "$", "^", "%b()", "%f[%w]", "%1", "%2",
  "\0", "\xe9", "[\0b]", "x", "%x", "(", ")", "()", "(a)", "(%w+)", "(.-)", "[", "%", "[a", "-", "%]", ",", "="}
local quant = {"", "", "", "", "*", "+", "-", "?"}
local chars = {"a", "b", "c", " ", " ", ",", ".", "(", ")", "1", "=", "%", "]", "\0", "\xe9", "x", "$", "^", "-", "ab", "aaa"}
local function text(n) local t = {} for i = 1, r(0, n) do t[i] = chars[r(#chars)] end return table.concat(t) end
local function pat() local t = {} if r(8) == 1 then t[1] = "^" end for i = 1, r(0, 4) do t[#t + 1] = items[r(#items)] .. quant[r(#quant)] end return table.concat(t) end
local h, n = 7, 0
local function add(...)
  n = n + 1
  for i = 1, select("#", ...) do local s = tostring((select(i, ...))) for j = 1, #s do h = (h * 31 + s:byte(j)) & 0xffffffffffff end h = h * 7 + 1 & 0xffffffffffff end
end
local function all(s, p, init) local c = 0 for a, b in s:gmatch(p, init) do add(a, b) c = c + 1 if c > 200 then break end end return c end
for i = 1, 4000 do
  local s, p = text(r(4) == 1 and 60 or 12), pat()
  local init = r(3) == 1 and r(-5, 16) or 1
  add(pcall(string.find, s, p, init)) add(pcall(string.match, s, p, init)) add(pcall(all, s, p, init))
  add(pcall(string.gsub, s, p, "<%0>")) add(pcall(string.gsub, s, p, "", r(3))) add(pcall(string.gsub, s, p, function(a) if r(2) == 1 then return a and "_" end end))
  if i % 100 == 0 then print(i, n, h) end
end
