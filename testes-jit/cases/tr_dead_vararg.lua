-- tier 2, 'liveness': VARARG with one result writes one slot, and that may be a
-- variable below temporaries that are read later: 't[k], x = v, ...'
local function f (n, ...)
  local x, s, t = 0, 0, {}
  for i = 1, n do
    local a = i * 3 + s % 7
    s = (s + a * a - i) % 1000003
    s = (s * 5 + a * i) % 1000003
    t[i * 2 + 1], x = a, ...
    s = s + x
  end
  return s, t
end
for r = 1, 3 do
  local s, t = f(100, 7)
  local o = {}
  for i = 1, 100 do o[#o + 1] = tostring(t[i * 2 + 1]) end
  print(r, s, table.concat(o, " "))
end
