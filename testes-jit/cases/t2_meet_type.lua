-- tier 2: a local that is a number on one path and a table on the other has
-- no type where they meet.  Taking one of the two would be right as well (a
-- guard on the other path), but that guard would fail in every second
-- iteration (point t2.meet.type; pinned below, decide.sh).
-- decide: deopts 0;
local function mix(t, u, n)
  local s = 0
  for i = 1, n do
    local v
    if i & 1 == 0 then v = t[2]; s = s + v[1] + v[2] else v = i * 2; s = s + v end
    u[i] = v
    s = s + i * 3
  end
  return s
end
for r = 1, 3 do
  local u, t = {}, {0, {3, 4}}
  print(mix(t, u, 40), u[1], u[2] == t[2], u[39], u[40] == t[2])
end
