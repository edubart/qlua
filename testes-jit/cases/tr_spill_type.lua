-- regions: a result whose type at the last pass is not the one the
-- register was chosen for.  An upvalue that got no register loses its known
-- type ('spill' of ljit_r_tr.c), so the type of an operand is guessed again
-- per instruction, and an instruction planned as integer computes a float
-- (or the reverse): it must not go to the register of the same number in
-- the other bank, which holds another live value ('setreg').  The upvalues
-- change type between calls, so that the versions disagree.
local U1, U2, U3, U4 = 1, 2, 3, 4
local function f (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    for j = 1, 3 do end
    for j = 1, 3 do
      x8 = 2 - U2
      x4 = 2 * (U4 - U3)
      x7 = x8 + (x1 + 2)
      x1 = x5 * (U2 * 2)
    end
    U3 = U4 * U1
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function g (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    for j = 1, 3 do x5 = x7 * (x6 + 2.5) end
    x3 = 5 - U1
    U4 = x3 - (x8 - 4.5)
    for j = 1, 3 do
      x9 = x9 - U2
      U1 = 5 - U2
    end
    for j = 1, 3 do end
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
-- (h1 to h6: found by a search over generated programs, as which of them
-- meets the guard depends on the order in which registers are given)
local function h1 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x7 = 5+U3
    U3 = 2.5*(x3-x9)
    x7 = x8*(U4+2.5)
    for j = 1, 3 do
      x8 = x8*(U3*5)
      U2 = 4*(U1+x4)
      x8 = U2+x1
      x4 = 0.5*x5
    end
    x7 = 2.5*(x8+x5)
    x1 = x8*(U4+0.5)
    for j = 1, 3 do
      U4 = 2.5-x4
      U3 = 0.5*(x6+x2)
      x7 = 0.5*(x2-U4)
    end
    U2 = x2+x2
    for j = 1, 3 do
    end
    x2 = 5*x6
    U3 = 5+x6
    x3 = 2*U1
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function h2 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x9 = x8-(x3-4)
    U1 = 4*(x2+U3)
    x8 = x7-(U3+4)
    for j = 1, 3 do
      U2 = U1*(x3+4.5)
      x3 = x6+x8
      x3 = 2.5*(x8-x4)
      x4 = x9+(x6+2.5)
    end
    x6 = 5-x1
    x6 = 4*(x7-x1)
    for j = 1, 3 do
      U3 = 4.5-U1
      x2 = 0.5+x6
      x9 = 4.5*(U4+x7)
      x8 = 4*(x4-x5)
    end
    U1 = x2-x4
    x8 = x1*U3
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function h3 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    U2 = x8-x9
    x4 = 4.5*U4
    x8 = 0.5*(U3-U4)
    for j = 1, 3 do
      x2 = x3-x6
      x9 = 2*(x2-U1)
    end
    x3 = 0.5*(x2-x6)
    for j = 1, 3 do
    end
    x3 = U3+x4
    x5 = U3-(U1*4)
    for j = 1, 3 do
      x6 = x1+x4
      U4 = 2*(x2-x3)
      U2 = 4.5*(x2-U2)
    end
    U1 = x6-x4
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function h4 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x5 = 2.5*(x4-x1)
    for j = 1, 3 do
      x4 = x5+(U1-5)
      x1 = 2.5*U4
    end
    x4 = x3-(U1*2.5)
    U1 = x3*x6
    for j = 1, 3 do
      x2 = 0.5*(U1-U3)
      x1 = 2+x6
    end
    U1 = x7*x5
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function h5 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x1 = x3*(x5*2.5)
    x9 = x4-(U1-0.5)
    for j = 1, 3 do
    end
    x6 = U1+(x2+4.5)
    x1 = x2+(x1+0.5)
    x8 = x5-(U3*0.5)
    for j = 1, 3 do
      x9 = 2*(U4+U4)
      x6 = x5-(U4+4.5)
      x8 = U1+x5
      x1 = x4+(x5*5)
    end
    x8 = U3*U1
    U2 = x8*(x4-4)
    x1 = 2*(U1-U4)
    x3 = x3*x5
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local function h6 (n, x)
  local x1, x2, x3, x4, x5, x6, x7, x8, x9 = x, x, x, x, x, x, x, x, x
  for i = 1, n do
    x9 = x9+(x6+0.5)
    for j = 1, 3 do
      x4 = x3-(U2-4)
      x8 = 2.5*(U1+x2)
      x1 = 4*(U3+x7)
      x5 = x3-(x4-4)
    end
    x6 = 4.5*x9
    x7 = 4*(x3+U3)
    x4 = x7-(x1*4.5)
    for j = 1, 3 do
      x7 = 2.5*(x8-x9)
      x3 = x6-x2
      x8 = 2*x1
      x1 = 4*x7
    end
    x7 = U1*(x4*0.5)
    U1 = x5-(x5+4.5)
    x1 = 4*U3
  end
  return U1, U2, U3, U4, x1, x2, x3, x4, x5, x6, x7, x8, x9
end
local V = {1, 2, 3, 0.25, 2.5, -7, 0.5, 5}
for _, h in ipairs{f, g, h1, h2, h3, h4, h5, h6} do
  for r = 1, 16 do
    for k = 1, 4 do
      local s = r * 5 + k * 3
      U1, U2, U3, U4 = V[s % 8 + 1], V[s // 8 % 8 + 1], V[s % 5 + 1], V[k]
      print(r, k, table.concat({h(k == 2 and 200 or 60, V[s % 8 + 1])}, " "))
    end
  end
end

-- (the same from a search on 2026-12-24, after registers were given in another order)
do
local U1,U2,U3,U4=1,2,3,4
local function f(n,x)
local x1,x2,x3,x4,x5,x6,x7,x8,x9=x,x,x,x,x,x,x,x,x
for i=1,n do
x4=x3-x1
x4=x4*U3
x6=x5*x8
for j=1,3 do
x6=U2*(x6+U2)
x2=4.5+x8
x8=U1-x3
x6=U1+x5
end
x6=U1-U3
x1=x9*x9
x4=U4+x1
for j=1,3 do
x7=x2*U2
end
x9=x9+x2
for j=1,3 do
x3=x5-U1
U3=x7-x4
x2=x6*(x3+x7)
x4=x5*(x2-U4)
x9=U1*U3
end
end
return U1,U2,U3,U4,x1,x2,x3,x4,x5,x6,x7,x8,x9 end
local V={1,2,3,0.25,2.5,-7,0.5,5}
for r=1,8 do for k=1,4 do local s=r*5+k*3 U1,U2,U3,U4=V[s%8+1],V[s//8%8+1],V[s%5+1],V[k] print(table.concat({f(k==2 and 100 or 40,V[s%8+1])},' ')) end end
end
do local W={1,0.5,3,2.25,7,-4.5,0,1e3}  -- (upvalues and slots that change their type)
do local U1, U2
local function f(n, a, b) local x1, x2, x3, x4, x5, x6 = a
x2 = b
x3 = a
x4 = a
for i = 1, n do
U2 = 3-U2
x5 = 3+(U2+x1)
if i % 3 == 0 then
U1 = 4.5+1
else
x4 = U2-(x4-x4)
for j = 1, 3 do
U2 = x2*x3
end
end
x2 = x2+(2-x4)
x5 = 4.5-(1+U1)
end
return U1, U2, x1, x2, x3, x4, x5, x6 end
for r = 1, 12 do
U1 = W[(r * 5 + 1) % 8 + 1]
U2 = W[(r * 2 + 2) % 8 + 1]
print(1, f(r % 3 == 0 and 40 or 7, W[r % 8 + 1], W[(r * 3) % 8 + 1])) end end
do local U1, U2, U3
local function f(n, a, b) local x1, x2, x3, x4, x5, x6, x7 = a
x3 = a
x5 = b
x6 = b
x7 = a
for i = 1, n do
x4 = x5+(x3*U2)
x2 = U2*x5
if i % 3 == 0 then
if i % 3 == 0 then
U1 = U2+(3*U3)
else
U1 = U2-x1
end
end
for j = 1, 3 do
U2 = 1+(x1*x5)
if i % 4 == 0 then
U2 = x1
x4 = x7+(x1-x6)
else
x2 = x6-(x4*0.5)
x5 = x7*(U3-x1)
end
end
U1 = U1 % 1000
U2 = U2 % 1000
U3 = U3 % 1000
end
return U1, U2, U3, x1, x2, x3, x4, x5, x6, x7 end
for r = 1, 12 do
U1 = W[(r * 5 + 1) % 8 + 1]
U2 = W[(r * 7 + 2) % 8 + 1]
U3 = W[(r * 4 + 3) % 8 + 1]
print(5, f(r % 3 == 0 and 40 or 7, W[r % 8 + 1], W[(r * 3) % 8 + 1])) end end
end
