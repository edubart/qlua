-- an inlined 'pcall' is left at a call with more open arguments than the frame has room
local st = {n=0}
local function g(x) st.n = st.n + 1; return x, 2, 3, 4, 5, 6, 7, 8, 9, x end
local function s1(a,b,c,d,e,f,g,h,i,j) return j end
local function s2(a,b,c,d,e,f,g,h,i,j) return j + 0 end
local function p(x, b) return b.h(g(x)) end
local b, c = {h=s1}, {h=s2}
local function run(n)
  for i = 1, n do
    local ok, v = pcall(p, i, i % 50 == 0 and c or b)
    if v ~= i then print(i, ok, v) end
  end
end
for i = 1, 30 do run(49) end
for i = 1, 6 do run(100) end
print(st.n)
