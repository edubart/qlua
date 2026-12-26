-- loops whose constant limits are more than 2^63 - 1 apart; steps of any size
local function f(s)
  local n = 0
  for i = -2, math.maxinteger, s do n = n + 1; if n == 10 then break end end
  local m = 0
  for i = -2, 0x7fffffffffffffff, s do m = m + 1; if m == 10 then break end end
  return n, m
end
local n, m
for k = 1, 200 do n, m = f(1 << 62) end
print(n, m)

do
-- constant bounds whose difference passes maxinteger
local function f()
  local n, l = 0, 0
  for i = 0x8000000000000000, 0x7fffffffffffffff, 0x4000000000000000 do n = n + 1; l = i; if n > 10 then break end end
  return n, l
end
for k=1,300 do local n,l=f(); if k%60==1 then print(n,l) end end

end
do
local function f()
  local n, l = 0, 0
  for i = 0x7fffffffffffffff, 0x8000000000000000, -0x4000000000000000 do n = n + 1; l = i; if n > 10 then break end end
  return n, l
end
for k=1,300 do local n,l=f(); if k%60==1 then print(n,l) end end

end
do
local function f()  -- step 3 between constants
  local n,s = 0,0
  for i = -5, 0x7fffffffffffffff, 0x3fffffffffffffff do n=n+1 s=s~i if n>9 then break end end
  for i = 0x7fffffffffffffff, -9, -0x3fffffffffffffff do n=n+1 s=s~i if n>19 then break end end
  return n,s
end
for k=1,100 do local n,s=f() if k%50==0 then print(n,s) end end
local function g(st) local n=0 for i=-2,0x7fffffffffffffff,st do n=n+1 if n>9 then break end end return n end
for k=1,100 do local n=g(0x3fffffffffffffff) if k%50==0 then print(n) end end

end
-- the sign of a NaN: the first of two counts, also when that is a constant
do
local z,r=0,nil
for i=1,300 do
  local a=(-8.0)^0.5      -- a NaN, folded in the region
  local x=-(0/z)          -- one of the other sign
  r={tostring(a+x),tostring(x+a),tostring(a*x),tostring(x*a)}
end
print(table.concat(r," "))

end
-- tables that share tables, 40 deep: each is looked at once
local code = {"local i = ... local t0 = {v = i}"}
for j = 1, 40 do code[#code + 1] = ("local t%d = {p = t%d, q = t%d}"):format(j, j - 1, j - 1) end
code[#code + 1] = "return t40.p.q ~= nil"
local f, n = load(table.concat(code, "\n")), 0
for i = 1, 1000 do if f(i) then n = n + 1 end end
print(n)
