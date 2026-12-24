-- tier 2: a field that is nil at times.  The baked accesses (tm_bgetm, tm_bset*)
-- want a value there; a version of the region has the code of tier 1 for the
-- field that keeps failing (point t2.field.leave: the region would be left
-- each time).  The numbers are from LUA_JIT_THRESHOLD=0.
-- decide: entries 29; deopts 2;
local C = {}; C.__index = C
local function run (...t)        -- (compiled after its first iteration)
  local o, n = t[1], t[2]
  local s = 0.0
  for i = 1, n do
    local v = o.spare
    if v then o.spare = nil else o.spare = s * 0.5; v = i * 1.0 end
    s = s * 0.25 + v
    s = s + i * 0.5; s = s - i * 0.25; s = s * 0.5 + 1.0
  end
  return s
end
local o = setmetatable({spare = 1.5, a = 1, b = 2}, C)
for r = 1, 6 do print(run(o, 400), o.spare) end
C.spare = 2.5                    -- the class has the field now
print(run(o, 9), o.spare)
C.spare = nil
C.__newindex = function (t, k, v) rawset(t, k, v + 1) end
print(run(o, 9), o.spare)
C.__newindex = nil
print(run(o, 9), rawget(o, "spare"))
