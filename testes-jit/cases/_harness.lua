-- shared harness for diff.sh cases: case(name, f) runs f HOT times (so any
-- threshold compiles it) and prints the first and the last (hot) result.
local HOT = tonumber(os.getenv("JITDIFF_HOT")) or 60
return function (name, f)
  local first, last
  for it = 1, HOT do
    local r = table.pack(pcall(f, it))
    for i = 1, r.n do r[i] = tostring(r[i]) end
    local s = table.concat(r, " ", 1, r.n)
    if it == 1 then first = s end
    last = s
  end
  print(name, first, (last ~= first) and ("[hot] " .. last) or "")
end
