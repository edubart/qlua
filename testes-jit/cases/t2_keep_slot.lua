-- a table that a loop looks up in every turn, into a local that exists already
local m={} local function mk(j) local t={} for i=1,40 do t[i]=j*1000+i+0.0 end return t end
local function f(a,d,n) local s=0.5 for i=1,n do s=s*0.125+a[i] a=d a=m[1] end return s end
for r=1,4 do m[1]=mk(1) local a,b,d=mk(2),mk(3),mk(4) print(r,f(a,d,2),f(a,d,3),f(a,d,8)) end
