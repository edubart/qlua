-- Regions: what had not run when the region was compiled (a read of a global)
-- leaves it; when it runs again and again, a version of the region has it.
-- Without that version ('t2.cold.runs') every iteration would leave.
-- decide: deopts 4;
SEEN = 0
STEP = 1
local function work (n, from)
  local s = 0
  for i = 1, n do
    s = s + i * STEP
    if i > from then
      local x = SEEN
      s = s + x * 2 - i
    end
    s = s * 0.5 + i
  end
  return s
end
for it = 1, 40 do print(work(50, it <= 20 and 50 or 5)) end
