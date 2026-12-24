-- A region leaves inside of an inlined '__lt' for code that sets a count hook:
-- the return of '__lt' then finishes the comparison in the interpreter, and
-- the hook does not see the JMP after it (t1.mm.cmpjump)
-- release only
do
local k,l=0,0
local function g(a,b) a.n=a.n+1 if a.n%4001==0 then what() end return a.k<b.k end
local mt={__lt=g} local a,b=setmetatable({k=1,n=0},mt),setmetatable({k=2,n=0},mt)
function what () debug.sethook(function() k=k+1 l=(l*3+debug.getinfo(2,"l").currentline)%1000003 if k%25==0 then debug.sethook() end end,"",1) end
local function lt(a,b,n) local s=0
 for i=1,n do
  if a<b then 
    s=s+i
  end 
 end return s end
local function gt(a,b,n) local s=0
 for i=1,n do
  if b<a then 
    s=s+i
  else
    s=s+1
  end 
 end return s end
for i=1,30 do io.write(lt(a,b,1000)," ",gt(a,b,1000)," ",k," ",l,"\n") end
end
