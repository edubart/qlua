-- a field read as a table or nil, a store that changes a type, and the field again as a
-- table: what is read from that one stays behind its check
local s = {y="a"}
local function f(t)
  local q = t.x
  s.y = true
  local z = t.x.z
  s.y = "a"
  return z, q
end
local mk = {
 function(i) return {x={z=i}} end,
 function(i) return {a=1,x={z=i}} end,
 function(i) return {b=1,c=2,x={z=i}} end,
 function(i) return {d=1,e=1,g=1,h=1,x={z=i}} end,
 function(i) return {k=1,x={z=i}, m=1,n=1,o=2,p=3} end,
}
local cnt, bad = 0, 0
local function run(a, b, nils)
for i = a, b do
  local t = mk[i % #mk + 1](i)
  if nils and i % 7 == 0 then t.x = nil end
  local ok, z, q = pcall(f, t)
  if ok then cnt = cnt + z else bad = bad + 1; s.y = "a" end
end end
run(1, 300)
run(1, 100, true)
run(1, 2000)
run(1, 300, true)
print(cnt, bad)
