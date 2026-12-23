--@ other small=24
-- Naive recursive Fibonacci.
-- Stresses: Lua function call/return overhead, integer add and compare.

local function fib(n)
  if n < 2 then
    return n
  end
  return fib(n - 1) + fib(n - 2)
end

local n = tonumber(arg and arg[1]) or 36

print(string.format("fib %d", fib(n)))
