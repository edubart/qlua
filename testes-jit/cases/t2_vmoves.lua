-- more floats than registers over a loop's turns, and as many integers as registers
local max=math.max
local function f2 (m, a, b, n, k)
  local s, x, y, d = 0.5, 1.5, 2.5, m[4]
  local p1, p2, p3, p4, p5 = 0.5, 0.25, 1.5, 2.5, 3.5
  for r = 1, k do
    a = m[r % 4 + 1] for i = 2, n do p1 = p1 + x; p2 = p2 * 0.5 + p1; p3 = p3 - p2; p4 = p4 * 0.25 + p3; p5 = p5 + p4 * 0.125
      do if i % 2 == 0 then local q = a; a = b; b = q; q[i] = 0.25 end end
      do x = y * 0.5 + 0.5 end
      do x = max(x, d[i - 1]) end
      s = s + p5 * 0.001
       end
  end
  return s
end
local function mk(n,f,o) local t={} for i=-2,n+1 do t[i]=i*f+0.25 end if o then t[n]=o end return t end
for c=1,60 do
  local n = 4 + c*7%24
  local m={mk(n,0.5,c%5==1 and "4"),mk(n,-0.75),mk(n-(c%3)*2,1.25),mk(c%4==0 and n-2 or n,0.1)}
  print(c,pcall(f2,m,m[1],m[2],n,3))
end
