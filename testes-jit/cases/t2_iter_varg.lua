-- an iterator with '...' is called, not inlined
local function f()
  local n = 0
  for i in function (...) local s, c = ...; if c < s then return c + 1 end end, 9, 0 do n = n + i end
  return n
end
for i = 1, 2000 do assert(f() == 45) end
print(f())
