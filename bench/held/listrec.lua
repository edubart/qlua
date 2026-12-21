-- Singly linked lists of cons cells in the style of the classic 'List'
-- benchmark (Gabriel's TAK on lists): builds lists, measures them recursively
-- and runs the list version of Takeuchi's function, whose comparisons use a
-- recursive 'is shorter than' instead of integers.
-- Stresses: small table allocation, recursion, field reads, short-lived
-- garbage.

local N = tonumber(arg and arg[1]) or 900

local function cons(head, tail)
  return { head = head, tail = tail }
end

-- The list n, n-1, ..., 1.
local function make_list(n)
  if n == 0 then
    return nil
  end
  return cons(n, make_list(n - 1))
end

local function length(list)
  if list == nil then
    return 0
  end
  return 1 + length(list.tail)
end

local function sum(list)
  local s = 0
  while list do
    s = s + list.head
    list = list.tail
  end
  return s
end

local function is_shorter_than(x, y)
  local x_tail, y_tail = x, y
  while y_tail ~= nil do
    if x_tail == nil then
      return true
    end
    x_tail = x_tail.tail
    y_tail = y_tail.tail
  end
  return false
end

-- Takeuchi's function on lists: the length of a list stands for a number.
local function tail(x, y, z)
  if is_shorter_than(y, x) then
    return tail(tail(x.tail, y, z),
                tail(y.tail, z, x),
                tail(z.tail, x, y))
  end
  return z
end

local function reverse(list)
  local result = nil
  while list do
    result = cons(list.head, result)
    list = list.tail
  end
  return result
end

local function append(a, b)
  if a == nil then
    return b
  end
  return cons(a.head, append(a.tail, b))
end

local checksum = 0
for round = 1, N do
  local result = tail(make_list(15), make_list(10), make_list(6))
  local len = length(result)
  if len ~= 10 then
    error("wrong result length " .. len)
  end
  -- some list surgery on longer lists, checked against closed forms
  local long = append(make_list(300), reverse(make_list(300)))
  if length(long) ~= 600 or sum(long) ~= 300 * 301 then
    error("append/reverse failed")
  end
  checksum = checksum + len * round + sum(result) + length(long)
end

print(string.format("listrec %d", checksum))
