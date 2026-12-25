-- string functions without their string: what an earlier call left in the stack,
-- at the place of the argument, is none
local up, rep = string.upper, string.rep
local function f (how)
  local s = up("ab")
  if how then return (up()) end
  return s
end
local function g (how)
  local s = rep("ab", 2)
  if how then return (rep()) end
  return s
end
for i = 1, 200 do f(); g() end
local function deep (n) return n > 0 and 1 + deep(n - 1) or 0 end
for i = 1, 3 do
  deep(12)  -- (new CallInfos for those that the errors freed)
  print(f(), pcall(f, true))
  deep(12)
  print(g(), pcall(g, true))
end
