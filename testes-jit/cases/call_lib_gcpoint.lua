-- string functions called without a C frame whose results are long: they are no
-- short strings, so the collector must run inside the loop and not only after it.
-- (Of another string in each turn, or it would be made once, before the loop)
local long = {("p"):rep(50), ("q"):rep(50)}
for _, op in ipairs{"up(long[i % 2 + 1])", "long[i % 2 + 1]:sub(1, 45)", "rep(long[i % 2 + 1], 2)"} do
  local loop = load("local long, up, rep = ... return function (n) for i = 1, n do local s = " ..
                    op .. " end end")(long, string.upper, string.rep)
  for r = 1, 2 do
    local now, where = "inside"
    setmetatable({}, {__gc = function () where = now end})
    loop(20000); now = "after"; collectgarbage()
    print(op, where)
  end
end
