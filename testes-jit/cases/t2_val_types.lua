-- values that are no numbers in loops of the value compiler: booleans, strings,
-- functions and nil are kept, tested, compared and carried to the next turn
do
local t={} for i=1,200 do t[i]=i%7 end
local names={} for i=1,200 do names[i]="n"..(i%5) end
local bs={} for i=1,200 do bs[i]=i%3==0 end
local o={on=true,off=false,name="x",f=print,g=function() end,no=1}; o.no=nil
local up,ub,us="u",true,nil
local function f(n)
  local found,last,c,m,s=false,nil,0,"k",0
  for i=1,n do
    local x=t[i]
    if x==3 then found=true end
    if names[i]=="n2" then c=c+1; m=names[i] end
    if bs[i] then s=s+1 elseif not found then s=s+2 end
    if o.on and not o.off then s=s+1 end
    if o.name=="x" then s=s+1 end
    if ub then s=s+1 end
    if us==nil then s=s+1 end
    if up~="v" then s=s+1 end
    last=bs[i]
    local z = x>3 and x or 2
    local w = x>3
    if w then s=s+z end
  end
  return found,last,c,m,s,o.g~=nil
end
for i=1,300 do f(200) end
print(f(200)) print(f(2))
us=5 print(f(100)) us=nil o.off=true print(f(100)) names[50]=4 print(f(100)) bs[7]=nil print(f(100)) ub=nil print(f(100))
end
do -- one that never changes, in memory
local function f(M,n) local c=0 local b1=true
for j0=1,3 do local j1=2
repeat j1=j1+1 c = b1 and c+1 or c M[j1]=1.5 until j1>9 end
return c end
local M={} for i=1,10 do M[i]=i*0.5 end
for i=1,7 do io.write(f(M,8)," ") end print()
end
do
local function T(name,f) for i=1,100 do f(50) end print(name,f(50),f(3)) end
local t,bs,ns={}, {}, {} for i=1,50 do t[i]=i%7 bs[i]=i%3==0 ns[i]="n"..i%5 end
local o={on=true,off=false,name="x"} o.z=1 o.z=nil
T("found",function(n) local r=false for i=1,n do if t[i]==3 then r=true end end return r end)
T("names",function(n) local r=0 for i=1,n do if ns[i]=="n2" then r=r+1 end end return r end)
T("mname",function(n) local r=0 for i=1,n do r=ns[i] end return r end)
T("bs",function(n) local r=0 for i=1,n do if bs[i] then r=r+1 end end return r end)
T("lastb",function(n) local r=nil for i=1,n do r=bs[i] end return r end)
T("on",function(n) local r=0 for i=1,n do if o.on and not o.off then r=r+1 end end return r end)
T("nm",function(n) local r=0 for i=1,n do if o.name=="x" then r=r+1 end end return r end)
T("nilf",function(n) local r=0 for i=1,n do if o.z==nil then r=r+1 end end return r end)
T("andor",function(n) local r=0 for i=1,n do local x=t[i] local z=x>3 and x or 2 r=r+z end return r end)
T("cmp",function(n) local r=0 for i=1,n do local x=t[i] local z=x>3 if z then r=r+1 end end return r end)
T("not",function(n) local r=0 local z for i=1,n do z=not bs[i] if z then r=r+1 end end return r,z end)
local function f(A,n,b) local c=0 for i=1,n do c = b and A[i] or c end return c end
local A={} for i=1,20 do A[i]=i end
for i=1,30 do if i==20 then A[7]=2.5 A[8]=2.5 A[9]="x" A[10]=1.5 end io.write(f(A,i%10+1,true)," ") end
print()
end
do local function f(a, b, n) local c = 0 for i = 1, n do if a == b then c = c + 1 end end return c end
  for i = 1, 30 do io.write(f(nil, nil, 9), " ") end print(f(nil, false, 9)) end

-- an item that is loaded only for a test; one that is no boolean there
local function mixed (v) local t = {} for i = 1, 41 do t[i] = i % 3 == 1 end if v ~= nil then t[31] = v end return t end
for _, v in ipairs{0, "x", 1.5, false} do
  local tests = load[[
    local function tests (t, n)
      local a, b, c = 0, 0, 0
      for i = 1, n do
        if t[i + 1] then a = a + i end
        if not t[i] then b = b + i else c = c + 1 end
      end
      return a, b, c
    end
    return tests]]()
  for _ = 1, 3 do print(tests(mixed(), 40)) end
  print(tests(mixed(v), 40))
  local t = mixed() t[31] = nil print(tests(t, 40))
end

-- loops with several jumps back
do
local N = {} for i = 1, 200 do N[i] = {l = 0, r = 0, k = i * 7 % 200, f = i % 3} end
local function walk(i, n) local s, c = i, 0 while s < n do if s % 3 == 0 then s = s + 5 else s = s + 1 c = c + 1 end end return s, c end
local function two(x) local a, b, c = x, 1, 0 repeat a = a * 1.5 b = b + 1 c = c + 1 until a > 100 and b > 10 return a, b, c end
local function nest(n) local i, s = 0, 0 while true do while i % 7 ~= 0 do i = i + 1 s = s + i end if i > n then break end i = i + 1 end return i, s end
local function cont(n) local s, i = 0, 0 while i < n do i = i + 1 if i % 5 == 0 then goto c end if i % 7 == 1 then s = s + 0.5 goto c end s = s + i ::c:: end return s end
local function either(n) local s, i = 0, 0 repeat i = i + 1 if N[i].f == 1 then s = s + N[i].k elseif N[i].f == 2 then s = s - 1 end until i >= n or s > 5000 return s, i end
for r = 1, 60 do walk(1, 300) two(r) nest(100) cont(100) either(190) end
print(walk(2, 1000)) print(two(3)) print(two(300)) print(nest(300)) print(cont(300)) print(either(200))
end

-- integers against floats: exact only up to 2^53
do
local function f(x, n, d) local c = 0 while x < n do x = x * 1.5 + d c = c + 1 if c > 99 then break end end return c, x end
local function g(n, y) local c = 0 for i = 1, n do if i < y then c = c + 1 end if i == y then c = c + 100 end if y <= i then c = c + 1000 end end return c end
for _ = 1, 60 do f(1.5, 1000, 1.0) g(60, 30.5) end
print(f(1.5, 100000, 0.5)) print(g(60, 30.0), g(60, 30.5), g(60, 0/0), g(60, 1/0))
for _, n in ipairs{(1 << 53), (1 << 53) + 1, -(1 << 53), -(1 << 53) - 1, math.maxinteger, math.mininteger} do print(f(2.0^53, n, 1.0)) print(f(-2.0^53, n, 1.0)) print(f(2.0^63, n, 1.0)) end
local function h(a, x, n) local c = 0 for i = 1, n do if a + i > x then c = c + 1 end if a + i <= x then c = c + 100 end end return c end
for _ = 1, 60 do h(5, 20.5, 30) end
print(h((1 << 53) - 10, 2.0^53, 30), h(-(1 << 53) - 10, -2.0^53, 30), h(math.maxinteger - 3, 2.0^63, 9))
end

-- booleans whose tags are checked before the loop, tested on both ways
do
  local function count(t, n)
    local c, d = 0, 0
    for k = 1, n do
      if not t[k] then c = c + k end
      if t[k] then d = d + k end
    end
    return c, d
  end
  local t = {}
  for i = 1, 100 do t[i] = i % 3 == 0 end
  for _ = 1, 60 do count(t, 100) end
  print(count(t, 100))
  t[50] = nil; print(count(t, 100))
  t[50] = 0; print(count(t, 100))
end
