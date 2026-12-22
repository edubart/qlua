-- tier 2: the control variable of an integer loop set to a float by
-- debug.setlocal: OP_FORLOOP leaves its tag, so a region may not take it for
-- an integer after the loop's step because the step is one ('ints' in memop)
-- may crash: with lua_assert on, where stock itself does not allow it
local function set ()
  for q = 1, 40 do
    if debug.getlocal(2, q) == "i" then debug.setlocal(2, q, 1.5) break end
  end
end
local function F (n, set)
  local s, c = 0, 0
  for i = 1, n do
    s = s + i * 2
    c = c + 1
    if c == 3 then
      set()
      s = s - i
    end
  end
  return s
end
local last
for r = 1, 2000 do
  local v = F(6, set)
  if v ~= last then print(r, v) last = v end      -- 1 19.5, once
end
