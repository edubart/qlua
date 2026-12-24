-- a field of a table that is not created, read into a variable of a loop
local acc, q = 0, {}
local function body(t0)
do
do
local
p={x=t0,y=q}
local
p={x=t0,y=q}
local
u=p
for j=1,2
do
p={x=u.x+j,y=u}
u=p
end
end
do
local m={{t0,2},{x=3,y=q}}
acc=acc+m[1][1]+m[2].x
end
end
end
for t=1,40
do
local ok,a,b,c=pcall(body,t%3+1)
end
print(acc)
