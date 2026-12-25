-- A loop whose iterator is called as in tier 1 (LUA_JIT_VAL=2): it ends at the first
-- nil, not one turn later, also if only the next turn needs the type of its variable.
local rip = ipairs
local function next3(t, i) i = i + 1; if i <= 3 then return i, t[i] end end
local function o3(t) return next3, t, 0 end
local function f1(A, B, m, at, late, other)
  local s, n, g, lip, i, keep = 0, 0, 0, rip, 0
  while i < m do i = i + 1
    for i1, v1 in lip(A) do
    end
    for i1 in ipairs(B) do
      if late and i1 == at then B[i1 + 1] = nil end
    end
    if i == 25 then ipairs = other end
  end
end
local others = {
  function(t) return rip(t) end, o3, function(t) return rip(t), t, 1 end,
}
for it = 1, 40 do
  local n1, n2 = ({5, 0, 1, 9, 17})[it % 5 + 1], ({3, 8, 0})[it % 3 + 1]
  local A, B = {}, {}
  local kd = it % 7 == 6 and it % 6 + 1 or 1
  for i = 1, n1 do if kd == 1 then A[i] = i * 0.5 elseif kd == 2 then A[i] = i else A[i] = i % 2 == 0 end end
  for i = 1, n2 do B[i] = i % 2 == 0 end
  local ok, e = pcall(f1, A, B, 30, it % 4 + 1, it % 3 == 0, others[it % 3 + 1])
  if not ok then print(it, (e:gsub("^.-: ", ""))) end
end
print("ok")