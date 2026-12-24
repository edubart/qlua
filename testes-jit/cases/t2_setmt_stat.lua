-- 'setmetatable' as a statement, on a table that is not created
local setmt=setmetatable
local N={__index=function(t,k) return k end}
local function f(n) local s=0 for i=1,n do local t={x=i,y=1} setmt(t,N) s=s+t.x+t.y end return s end
for k=1,20 do print(f(50)) end
