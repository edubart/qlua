-- getmetatable and rawget of tables, of one class and of several
local A, B, C = {name = "a"}, {name = "b", more = 1}, {}
A.__index = A; B.__index = B
local objs = {setmetatable({x = 1}, A), setmetatable({x = 2, y = 3}, B), {}, setmetatable({}, C)}
local function class (t) return getmetatable(t) end
local function name (t) local m = getmetatable(t); return m and m.name end
local n = 0
for i = 1, 300 do if class(objs[1]) == A then n = n + 1 end end
for i = 1, 300 do if name(objs[i % 2 + 1]) == "a" then n = n + 1 end end
for i = 1, 300 do if class(objs[i % 4 + 1]) == nil then n = n + 1 end end
print(n)
-- t2.val.hidden: a '__metatable' comes and goes
B.__metatable = "hidden"
local h = 0
for i = 1, 400 do if class(objs[i % 2 + 1]) == "hidden" then h = h + 1 end end
B.__metatable = nil
for i = 1, 400 do if class(objs[i % 2 + 1]) == "hidden" then h = h + 1 end end
A.__metatable = false
for i = 1, 400 do if class(objs[1]) == false then h = h + 1 end end
A.__metatable = nil
for i = 1, 400 do if class(objs[1]) == A then h = h + 1 end end
print(h, class("") == getmetatable("a"), pcall(getmetatable))
-- rawget: no '__index'
local function raw (t) return rawget(t, "x") end
local function rawname (t) return rawget(t, "name") end
local s = 0
for i = 1, 300 do s = s + raw(objs[1]) + (rawname(objs[1]) == nil and 1 or 100) end
objs[1].name = "own"
for i = 1, 300 do s = s + raw(objs[i % 2 + 1]) + (rawname(objs[1]) == nil and 1 or 100) end
objs[1].x = nil
for i = 1, 300 do s = s + (raw(objs[i % 3 + 1]) or 7) end
print(s, pcall(raw, 1)); print(pcall(rawget, A))
