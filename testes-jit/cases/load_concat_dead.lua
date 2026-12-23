-- The dead slots that a concatenation leaves, seen by a metamethod through
-- debug.getlocal: 'luaV_concat' writes the operand after an empty one over
-- it.  Mutation point t1.concat.empty.
collectgarbage("stop")  -- (a cycle clears dead slots)
local seen
local probe = setmetatable({}, {__index = function ()
  local t = {}
  for i = 1, 40 do
    local name, v = debug.getlocal(2, i)
    if not name then break end
    if type(v) == "string" then t[#t + 1] = i .. "=" .. v end
  end
  seen = table.concat(t, " ")
end})

local function f (p, a, b, c, d)
  local r
  do local z = a .. b .. c .. d; r = z end
  local _ = p.x
  return r
end

local vals = {"", "k", "lm", "opqrstuvw"}
for round = 1, 3 do
  for _, a in ipairs(vals) do for _, b in ipairs(vals) do
    for _, c in ipairs(vals) do for _, d in ipairs(vals) do
      local r = f(probe, a, b, c, d)
      if round == 3 then print(r, seen) end
    end end
  end end
end
