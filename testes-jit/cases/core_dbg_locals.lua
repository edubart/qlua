local function peek(lvl)
  local t = {}
  for i = 1, 20 do
    local n, v = debug.getlocal(lvl or 2, i)
    if not n then break end
    if n:sub(1,1) ~= "(" then t[#t+1] = n .. "=" .. tostring(v) end
  end
  return table.concat(t, ",")
end
local function poke(name, val)
  for i = 1, 20 do
    local n = debug.getlocal(2 + 1, i)
    if n == name then debug.setlocal(3, i, val) return end
  end
end
local log = {}
local function f(n, mode)
  local s, x, k = 0, 0.5, 1
  for i = 1, n do
    s = s + i
    x = x * 1.5
    k = k + 2
    if i % 7 == 0 then
      log[#log+1] = peek(2)
      if mode == 1 and i == 14 then poke("s", 1.25) end
      if mode == 2 and i == 21 then poke("x", 3) end
      if mode == 3 and i == 28 then poke("k", 2^53) end
      if mode == 4 and i == 7 then poke("s", "100") end
    end
  end
  return s, x, k
end
for rep = 1, 40 do
  for mode = 0, 4 do
    log = {}
    local r = table.pack(pcall(f, 30, mode))
    if rep == 1 or rep == 40 then print(rep, mode, table.unpack(r, 1, r.n)) print(table.concat(log, " | ")) end
  end
end
-- while loops (no FORLOOP)
local function g(n)
  local i, acc = 0, 0.0
  while i < n do
    i = i + 1
    acc = acc + i / 2
    if i == n // 2 then log[#log+1] = peek(2) end
  end
  return acc
end
for rep = 1, 40 do log = {} local r = g(100) if rep % 13 == 1 then print(r, log[1]) end end
