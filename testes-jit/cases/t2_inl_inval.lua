-- tier 2 (t2inl): a region that inlined a Proto dies when that Proto is
-- freed: another Proto allocated at the same address must not pass its
-- Proto guard.  Each round compiles a fresh loop around a fresh callee,
-- drops the callee, collects, loads a different callee (likely at the
-- freed address) and runs the same loop with it.  Run by diff.sh and
-- stockdiff.sh (not with the harness: rounds are the repetition)
local loopsrc = [[
  return function (f, n)
    local s = 0
    for i = 1, n do s = s + f(i) end
    return s
  end]]
local out = {}
for round = 1, 40 do
  local loop = assert(load(loopsrc))()
  local f = assert(load("return function (x) return x * " .. round ..
                        " end"))()
  local a = loop(f, 50) + loop(f, 50) + loop(f, 50)
  f = nil
  collectgarbage(); collectgarbage()
  local g = assert(load("return function (x) return x * " .. (round + 1000)
                        .. " end"))()
  out[#out + 1] = a .. ":" .. loop(g, 50) .. ":" .. loop(g, 50)
end
print(table.concat(out, " "))
