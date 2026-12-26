-- strings with few characters that are no short strings: a file gives them when more is
-- asked for ('lua_pushexternalstring')
local fn=os.tmpname(); local f=io.open(fn,"w"); f:write("abc"); f:close()
f=io.open(fn); local e=f:read(5000); f:close(); os.remove(fn)
local function g(t, k) local n, m, q = 0, 0, 0
  for i=1,500 do local x=t[i%#t+1]; if x=="abc" then n=n+1 end; if x ~= "abc" then m=m+1 end; if x==k then q=q+1 end end return n, m, q end
for r=1,50 do g({"abc","d"},"abc") end
print(g({e,"d"}, "abc")) print(g({e,"abc"}, "abc")) print(g({e, "abc"}, e))
for r=1,50 do g({e,"d"},"abc") end
print(g({e,"d"}, "abc")) print(g({e,"abc"}, "abc")) print(g({e, "abc"}, e))
local o = {abc = 1}
local s = 0 for i = 1, 500 do s = s + (o[i % 2 == 0 and e or "abc"] or 100) end print(s)
s = 0 for i = 1, 500 do s = s + (o[e] or 100) end print(s)
local p = {} for i = 1, 500 do p[e] = i; p.abc = p.abc + 1 end local c = 0 for k in pairs(p) do c = c + 1 end print(c, p.abc)
s = 0 for i = 1, 500 do s = s + #(e .. "abc") + (e < "abd" and 1 or 0) + (e <= "abc" and 1 or 0) end print(s)
for i = 1, 500 do local t = {n = e} if t.n ~= "abc" then s = s + 1 end end print(s)
for i = 1, 500 do local ty = type(i) == "number" and e or "x"; if ty == "abc" then s = s + 1 end end print(s)
-- in lists of any values
do
local t={e,1,2.5,{},false}
local n=0
for i=1,500 do local x=t[i%5+1]; if x=="abc" then n=n+1 end end
print(n)
end
do
local t={e,1,"abc",2.5}
local u={"abc",1,"abc",2.5}
local n=0
for i=1,500 do if t[i%4+1]==u[i%4+1] then n=n+1 end end
print(n)
end
