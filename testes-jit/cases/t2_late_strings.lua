-- string functions in hot loops, late with arguments that their fast versions refuse or treat apart
local L300 = ("abc"):rep(100)
local P = ("abc"):rep(400) .. "x"
local bodies = {
  "r = #string.rep(S, x)", "r = string.rep(S, x)", "r = string.rep('a', x)", "r = S:rep(x)",
  "r = string.find(S, x)", "local a, b = S:find(x); r = b", "local a, b = S:find('c', x); r = a",
  "local a, b = S:find('b', x, true); r = b", "local a, b = S:find(x, 1, true); r = b",
  "local a, b, c = S:byte(1, x); r = c", "local a, b = S:byte(x, 5); r = b",
  "local a, b = S:byte(x, x + 1); r = a", "r = string.char(x)", "r = string.char(x, 66)",
  "r = S:sub(x)", "r = S:sub(2, x)", "r = S:sub(x, x)", "r = S:sub(1, x) == 'abc'",
  "r = T[S:sub(1, x)]", "T[S:sub(x)] = i; r = x", "r = string.find(x, 'c', 1, true)",
  "r = string.rep(x, 2)", "r = string.sub(x, 1, 2)", "r = string.byte(x, -2)", "r = string.find(P, x)",
}
local args = {["3"] = {"0", "-1", "-2", "-400", "1", "2", "40", "300", "255", "256", "math.maxinteger", "math.mininteger",
    "2.0", "2.5", "'2'", "nil", "{}"},
  ["'c'"] = {"''", "'b'", "'bc'", "'zz'", "'c+'", "'%a'", "'b.'", "'(b)c'", "'^a'",
    "S .. 'x'", "S", "99", "nil", "('abc'):rep(16)", "('abc'):rep(400)"}}
local function show(v)
  return type(v) == "string" and #v > 45 and #v .. v:sub(1, 5) or
    (tostring(v):gsub("^[^:]*:%d+: ", ""):gsub("0x%x+", "@"))
end
-- (an error frees the CallInfos that the fast versions need: calls make new ones)
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function try(f, from, n) deep(20); return pcall(f, from, n) end
for _, body in ipairs(bodies) do
  for _, first in ipairs { "3", "'c'" } do
    local lates = args[first]
    for _, S in ipairs { "abcabc", "", L300 } do
      local h, last = 0
      for _, late in ipairs(lates) do
        local X = {}
        for i = 1, 40 do X[i] = load("return " .. first)() end
        local f = load(([[local S, X, T, P = ...
          return function(from, n) local r; for i = from, n do local x = X[i]; BODY end return r end]]):gsub("BODY", function() return body end), "=f")(S, X, {abc = 1}, P)
        if try(f, 1, 30) then
          try(f, 1, 30)
          X[35] = load("local S = ...; return " .. late)(S)
          local _, a = try(f, 25, 35); local _, b = try(f, 33, 40)
          last = show(a) .. "|" .. show(b)
          for k = 1, #last do h = (h * 33 ~ last:byte(k)) & 0xffffffffff end
        end
      end
      if last then io.write(body, " ", first, " ", #S, " ", h, " ", last, "\n") end
    end
  end
end
