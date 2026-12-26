-- a program that traverses the registry while loops are compiled: the JIT adds nothing
-- there meanwhile (a new key can move the others); without the JIT's entries all goes on
local reg = debug.getregistry()

local function hot (k)  -- compiles a loop with a call and a constructor that grows
  return load([[
    local function f (x) return x + ]] .. k .. [[ end
    local function new (i) local t = {a = i}; t.b = i; t.c]] .. k .. [[ = f(i); return t end
    local s = 0
    for i = 1, 900 do local t = new(i); s = s + t.a + t.c]] .. k .. [[ end
    return s]])()
end

local function traverse (pad)
  local seen, n, twice, s = {}, 0, 0, 0
  for k = 1, pad do reg["pad" .. k] = k end
  for k in pairs(reg) do
    if type(k) == "string" and k:find "^pad" then
      if seen[k] then twice = twice + 1 end
      seen[k] = true; n = n + 1
      if n == 20 then s = s + hot(pad) end
    end
  end
  for k = 1, pad do reg["pad" .. k] = nil end
  return n, twice, s
end

for pad = 20, 64 do print(pad, traverse(pad)) end

for k in pairs(reg) do if type(k) == "userdata" then reg[k] = nil end end
collectgarbage()
local keep = {}
for i = 1, 500 do keep[i] = {i, i} end
for k = 1, 20 do if k % 5 == 0 then print(hot(k)); collectgarbage() end end
local n = 0
for i = 1, 500 do n = n + #keep[i] + keep[i][1] end
print(n)
