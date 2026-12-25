-- tier 2: functions with '...' that are really called are regions of their own,
-- entered after OP_VARARGPREP has moved the frame, also when C calls them
-- decide: entries 277;
local function out (name, ...)
  print(name, select("#", ...), ...)
end
local up = 0
local fs = {  -- (each in a field that changes: never inlined)
  function (a, ...) local s = select("#", ...) * 2 up = up + s return s + a end,
  function (...) local a, b = ... return b or 0, a or 0 end,
  function (a, ...) local f = function () a = a + 1 return a end return f() + f() end,
  function (f, ...) return f(...) end,  -- tail call
  function (n, ...) if n > 0 then return ... end return "none" end,
  function (a, ...t) t.n = t.n + a return t.n, t[1] end,  -- table of them
  function (...) while true do local x = ... return x end end,  -- loop at once
}
for i = 1, 21 do
  local f = fs[i % 7 + 1]
  if i % 7 == 3 then
    out("tail", f(math.max, i, i + 1), f(f, math.min, i, i + 1))
  else
    out("lua", f(i, 2, 3)); out("none", f(i)); out("c", pcall(f, i, 5, 6, 7))
  end
end
print(up)
-- more arguments than the stack had room for, a yield and an error in there
local function deep (n, ...)
  if n == 0 then coroutine.yield(select("#", ...)) return ... end
  local r = deep(n - 1, n, ...)
  return r + n
end
local co = coroutine.wrap(function () return deep(150) end)
print(co(), co())
print(pcall(fs[1], "x", 1))
print(pcall(fs[1], {}, 1))
