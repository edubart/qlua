-- result forwarding (ljit.c fwdselect): hooks that fire between a
-- producer and its forwarded consumer and change the produced local
-- (debug.setlocal), set from inside the compiled function by a callee
-- (the poll after the call leaves compiled code); count hooks of every
-- period, so that the hook lands on each instruction of the pair.
local function show (v)
  if type(v) == "number" then return math.type(v) .. ":" .. tostring(v) end
  return tostring(v)
end

local target = 3  -- line of the consumer, relative to 'pair'
local function linehook (ev, ln)
  local info = debug.getinfo(2, "S")
  if info.linedefined > 0 and ln == info.linedefined + target then
    local i = 1
    while true do
      local n, v = debug.getlocal(2, i)
      if n == nil then break end
      if n == "t" then debug.setlocal(2, i, type(v) == "number" and v + 1000 or v) end
      i = i + 1
    end
  end
end
local function setline () debug.sethook(linehook, "l") end
local function pair (sethook, x, y)
  sethook()
  local t = x * y
  local u = t + y
  debug.sethook()
  return t, u
end

local seen
local function counthook ()
  local i = 1
  while true do
    local n, v = debug.getlocal(2, i)
    if n == nil then break end
    if n == "t" and type(v) == "number" then
      seen[#seen + 1] = show(v)
      debug.setlocal(2, i, v + 1)
    end
    i = i + 1
  end
end
local function pair2 (period, x, y)
  debug.sethook(counthook, "", period)
  local t = x + y
  local u = t * 2
  local w = u - 1
  local c = w < 10
  debug.sethook()
  return t, u, w, c
end

for it = 1, 70 do
  local x = (it % 3 == 0) and it + 0.5 or it
  local t, u = pair(setline, x, 3)
  local t2, u2 = pair(function () end, x, 3)
  local out = { show(t), show(u), show(t2), show(u2) }
  for period = 1, 6 do
    seen = {}
    local a, b, c, d = pair2(period, x, 2)
    out[#out + 1] = period .. ":" .. show(a) .. "," .. show(b) .. "," ..
                    show(c) .. "," .. tostring(d) .. "[" .. table.concat(seen, ",") .. "]"
  end
  print(it, table.concat(out, " "))
end
