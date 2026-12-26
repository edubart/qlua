-- Functions of strings with integers that are floats, or numbers of either type (vlibcall).
local floor, char, byte, sub, rep = math.floor, string.char, string.byte, string.sub, string.rep
local function be16(v) return char(floor(v / 256), v % 256) end
local s = 0
for i = 1, 4000 do
  local v = i % 3 == 0 and i or i / 1
  local t = be16(v); s = s + byte(t, 1) * 256 + byte(t, 2.0)
  s = s + #sub(t, v % 2 + 1) + #rep("a", v % 4)
  s = s + #char(v % 128)
end
print(s)
print(pcall(be16, 1.5), pcall(sub, "abc", 1.5))
for i = 1, 200 do local ok = pcall(be16, i % 2 == 0 and i or i + 0.5); if ok ~= (i % 2 == 0) then print("bad", i) end end
