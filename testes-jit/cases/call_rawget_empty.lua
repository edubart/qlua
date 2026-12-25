-- a name that a table is going to get: its node is there from the start, empty
do
  local rawget, last = rawget
  local function new (i)
    local t = {}
    last = t
    local before = rawget(t, "late")
    t.late = i  -- (the first constant: the ltests build has no more in SETFIELD)
    return before, rawget(t, "late")
  end
  local n, s = 0, 0
  for i = 1, 100 do
    local b, a = new(i)
    if b == nil then n = n + 1 end
    s = s + a
  end
  print(n, s, last.late)
end

-- names that had a value
do
  local rawget, t = rawget, {a = 1, b = "b"}
  local function get (n)
    local s = ""
    for i = 1, n do s = type(rawget(t, "a")) .. type(rawget(t, "b")) end
    return s
  end
  print(get(100)) t.a = nil print(get(100)) t.b = nil print(get(100), next(t))
end
