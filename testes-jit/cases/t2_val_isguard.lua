-- A loop calls the function in a variable twice.  The check which function it is stays in the
-- loop at the first call, where another one came before, and the second call uses that check: its
-- reads of upvalues must not go before the loop, where a function without upvalues has none
-- mutant: t2.val.isguard
local up = 2
local function with (x) if x > 2 then return x + up end return x end
local function without (x) return x * 2 end

local function make ()
  return load[[
    return function (n, x, f)
      local s = 0
      for i = 1, n do
        s = s + f(x)  -- (reads no upvalue at first)
        s = s + f(i)
      end
      return s
    end]]()
end

local s = 0
for k = 1, 5 do
  local run = make()
  for j = 1, 8 do
    local f = j % 2 == 0 and without or with
    for i = 1, 40 do s = s + run(20, i % 5, f) end
    for i = 1, 40 do s = s + run(3, i % 5, i % 2 == 0 and without or with) end
  end
end
print(s)
