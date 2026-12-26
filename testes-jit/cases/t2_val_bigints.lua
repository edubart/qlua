-- The value compiler: integers above 2^53 from a list of both number types, as
-- keys and as limits of loops
local B = 1 << 53
local function f (A, H)
  local s = 0
  for i = 1, #A do s = s + H[A[i]] end
  return s
end
local function g (A, G)
  local s = 0
  for i = 1, #A do
    local n = 0
    for j = B - 2, A[i] do n = n + 1; if n > 20 then break end end
    s = s * 7 + n
  end
  return s
end
local H = {[1]=1.5, [2]=2.5, [B] = 3.5, [B + 1] = 4.5, [B + 2] = 7.5}
local A = {1.0, 2, 1, 2.0}
for t = 1, 100 do
  if t == 50 then A = {1.0, B + 1, B, 2} end
  print(f(A, H))
end
A = {1.0, 2, 1, 2.0}
for t = 1, 100 do
  if t == 50 then A = {1.0, B + 1, B, B + 0.0, B - 1} end
  print(g(A))
end
