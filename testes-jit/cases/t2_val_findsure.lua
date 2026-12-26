-- string.find with constant patterns in the value compiler: with those that cannot fail
-- it is called without catching errors (luaJ_issure, luaJ_f_sure); others fail as in stock
local subjects = {"", "  ab]c-12%", "x[^a]%d(1)", "line\n\t \0z", ("a "):rep(60)}
local patterns = {"^[ \t\r\n]*", "[^%s]", "^-?%d+%.?%d*", "[]]", "[^]]", "[%]a]", "%%", ".-c", "a-$", "%a+$", "^",
  "[a-]", "[%a-z]+", "%(", "[(]", "$", "%w*%s", "[^", "[", "[]", "[%", "[a", "[a%", "%", "a%", "%b()", "%f[%w]",
  "%1", "(a)", "()", "a)", "(", "[%z]", "\0", "[\0-\31]", ("a?"):rep(49), ("a?"):rep(60), ("a?"):rep(150) .. "a"}
for _, p in ipairs(patterns) do
  local f = load(([[local find = string.find
    return function (s, i, n)
      local a, b = 0, 0
      for k = 1, n do local x, y = find(s, %q, i); if x then a = a + x; b = b + y end end
      local x = s:find(%q)
      return a, b, x
    end]]):format(p, p), "=p")()
  for _, s in ipairs(subjects) do
    pcall(f, s, 1, 20)
    print(pcall(f, s, 1, 4)); print(pcall(f, s, -3, 4)); print(pcall(f, s, 4, 4)); print(pcall(f, s, 100, 4))
  end
end
