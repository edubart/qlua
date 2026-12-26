-- One check before a loop with step 1 that all of its items are floats: from the
-- first item on and from a later one, with short and long rows, and what must
-- fail it: an integer in the last 8, before them, far before them, a row that is
-- too short, a start before the first item.
local function row(n)
  local t = {}
  for i = 1, n do t[i] = i + 0.5 end
  return t
end

-- a function of its own for each fault, since a failed check is learned
local code = [[
  local function first(t, n)
    local s = 0.0
    for r = 1, 2 do
      for i = 1, n do s = s + t[i] * r end
    end
    return s
  end
  local function from(t, a, n)
    local s = 0.0
    for r = 1, 2 do
      for i = a, n do s = s + t[i] * r end
    end
    return s
  end
  local function const(t)
    local s = 0.0
    for r = 1, 2 do
      for i = 1, 12 do s = s + t[i] * r end
    end
    return s
  end
  return first, from, const
]]

local function try(name, n, at, v, a, last)
  local first, from, const = load(code)()
  local t, s = row(n), 0.0
  for i = 1, 60 do s = s + first(t, n) + from(t, 2, n) + const(row(12)) end
  local u = row(n)
  if at then u[at] = v end
  print(name, s, pcall(first, u, last or n))
  print(name, pcall(from, u, a or 2, last or n))
  if n == 12 then print(name, pcall(const, u)) end
end

for _, n in ipairs { 3, 8, 9, 12, 70 } do
  try("floats " .. n, n)
  try("integer last " .. n, n, n, 7)
  try("integer second " .. n, n, 2, 7)
  try("no number " .. n, n, 3, "x")
  try("too short " .. n, n, nil, nil, nil, n + 1)
  try("from 0 " .. n, n, nil, nil, 0)
  try("from -5 " .. n, n, nil, nil, -5)
end
try("integer in the middle", 70, 30, 7)

do  -- t2.val.last1, last: an array of 15 floats at the place of one of 16, whose last tag
    -- is still there
  local _, from = load(code)()
  local function new15()
    for _ = 1, 9 do
      local t = {.5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5}
      t[1] = t[2]
    end
    collectgarbage()
    return {.5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5, .5}
  end
  for _ = 1, 100 do from(new15(), 2, 15) end
  for _ = 1, 5 do print("end", pcall(from, new15(), 2, 16)) end
  _, from = load((code:gsub("a, n do", "a, n, 2 do")))()
  for _ = 1, 100 do from(new15(), 2, 15) end
  for _ = 1, 5 do print("end", pcall(from, new15(), 2, 16)) end
end

do  -- t2.val.first1: the bytes of the first item look like tags of floats
  local _, from = load(code)()
  local t = row(12)
  t[1] = string.unpack("d", ("\x13"):rep(8))
  for _ = 1, 100 do from(t, 1, 12) end
  print("start", pcall(from, t, -11, -4))
end

for _, step in ipairs { 2, -2 } do  -- t2.val.tail, tags: the same for other steps
  local function try(name, t, a, b)
    local by = load(([[
      local t, a, b = ...
      local s = 0.0
      for r = 1, 2 do
        for i = a, b, %d do s = s + t[i] * r end
      end
      return s
    ]]):format(step))
    if step < 0 then a, b = b, a end
    for _ = 1, 60 do by(row(math.max(a, b)), a, b) end
    print(name, step, pcall(by, t, a, b))
  end
  for _, n in ipairs { 6, 8, 10, 70 } do
    try("floats " .. n, row(n), 2, n)
    for _, at in ipairs { 2, n // 4 * 2, n } do
      local t = row(n)
      t[at] = 7
      try("integer " .. at, t, 2, n)
      t[at] = "x"
      try("no number " .. at, t, 2, n)
    end
    try("too short " .. n, row(n - 1), 2, n)
  end
end
