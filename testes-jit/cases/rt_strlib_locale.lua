-- Pattern classes read the locale's ctype table once per search
-- (lstrlib.c 'ms_setctype'): a gsub/gmatch callback that changes the
-- locale must be seen by the next match. Results must match stock Lua.
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local latin = os.setlocale("pt_BR.iso88591") or os.setlocale("en_US.iso88591")
os.setlocale("C")
local subj = "ab\224\233c d\200e,f\255 g\1h"
local function classes(s)
  local r = {}
  for _, c in ipairs{"%a", "%A", "%l", "%u", "%w", "%p", "%s", "%c", "%x",
                     "%g", "[%a]", "[^%a%s]", "[%l%d]", "%f[%a]%a+"} do
    r[#r + 1] = select(2, string.gsub(s, c, ""))
    r[#r + 1] = string.find(s, c .. "+") or 0
  end
  return table.concat(r, ",")
end
case("locale.classes", function ()
  local r = {classes(subj)}
  if latin then os.setlocale(latin, "ctype"); r[#r + 1] = classes(subj) end
  os.setlocale("C")
  return table.concat(r, "|")
end)
case("locale.switch_in_callback", function ()
  local n = 0
  local out = string.gsub(subj, "%a+", function (w)
    n = n + 1
    if latin then os.setlocale(n % 2 == 1 and latin or "C", "ctype") end
    return "<" .. w .. ">"
  end)
  os.setlocale("C")
  local r = {out}
  for w in string.gmatch(subj, "%a+") do
    r[#r + 1] = w
    if latin then os.setlocale(#r % 2 == 0 and latin or "C", "ctype") end
  end
  os.setlocale("C")
  return table.concat(r, "/")
end)
