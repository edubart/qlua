-- hooks switched on from a call-out inside a running tier-2 region
local cnt, lines = 0, {}
local mode = 0
local function out(x, i)
  if i == 4 then
    if mode == 1 then debug.sethook(function() cnt = cnt + 1 end, "", 7) end
    if mode == 2 then debug.sethook(function(_, l) lines[#lines + 1] = l end, "l") end
    if mode == 3 then debug.sethook(function(e) lines[#lines + 1] = e .. tostring(debug.getinfo(2, "l").currentline) end, "cr") end
    if mode == 4 then debug.sethook(function() local a, v = debug.getlocal(2, 2) lines[#lines + 1] = tostring(a) .. "=" .. tostring(v) end, "", 3) end
  end
  if i == 8 then debug.sethook() end
  return x
end
local function body(a, b, n)
  local s, f = 0, 0.5
  for i = 1, n do
    s = s + a * i
    f = f * 1.5 + b
    if i % 2 == 0 then s = s + out(i, i) end
    f = f - s
  end
  return s, f
end
local function nest(a, n)
  local s = 0.0
  for j = 1, 3 do
    for i = 1, n do s = s + a * i + j; if j == 2 then s = s + out(1, i) end end
  end
  return s
end
for m = 0, 4 do
  mode = m
  for r = 1, 4 do
    cnt, lines = 0, {}
    print(m, body(r, 0.5, 10), nest(r, 9), cnt, #lines, table.concat(lines, " "))
  end
end
