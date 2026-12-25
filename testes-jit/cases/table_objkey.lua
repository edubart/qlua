-- objects as keys: read, replaced and inserted by GETTABLE and SETTABLE
-- themselves ('t_hgetobj', 'T_NEWKEY')

local co = coroutine.create(function () end)
local keys = {{}, function () end, print, co, io.stdout, "short",
              ("long"):rep(20), true, 1.5}
local long2 = ("long"):rep(20)          -- equal to a key, another object

local function get (t, k) return t[k] end
local function set (t, k, v) t[k] = v end
local function dedup (list)             -- the same in a loop
  local seen, n = {}, 0
  for i = 1, #list do
    local o = list[i]
    if not seen[o] then seen[o] = true; n = n + 1 end
  end
  return n
end

for r = 1, 60 do
  local t = {}
  for i, k in ipairs(keys) do
    assert(get(t, k) == nil)
    set(t, k, i)                        -- new key (some rehash)
    assert(get(t, k) == i)
    set(t, k, {i})                      -- replaced
  end
  for i, k in ipairs(keys) do assert(get(t, k)[1] == i) end
  assert(get(t, long2)[1] == 7)
  set(t, long2, 0); assert(get(t, keys[7]) == 0)
  set(t, keys[1], nil); assert(get(t, keys[1]) == nil)
  set(t, keys[1], 5); assert(get(t, keys[1]) == 5)    -- a key without value
  set(t, keys[2], nil); set(t, {}, nil)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  assert(n == #keys - 1)

  local list = {}
  for i = 1, 40 do list[i] = keys[i % #keys + 1]; list[40 + i] = {} end
  assert(dedup(list) == #keys + 40)

  -- an integer with the bits of the key's address
  local o = {}
  local a = math.tointeger(string.format("%p", o))
  assert(get({[a] = 1}, o) == nil)

  -- metamethods, also for keys that have no value
  local log = {}
  local p = setmetatable({}, {__index = function (_, k) return k end,
              __newindex = function (_, k, v) log[k] = v end})
  assert(get(p, o) == o); set(p, o, r)
  assert(log[o] == r and rawget(p, o) == nil)
  setmetatable(p, nil); set(p, o, 1); assert(get(p, o) == 1)
  setmetatable(p, {}); set(p, co, 2); assert(get(p, co) == 2)
end

-- old tables: the new key and value stay alive; dead keys go
for _, mode in ipairs{"incremental", "generational"} do
  collectgarbage(mode)
  local t, w = {}, setmetatable({}, {__mode = "k"})
  for i = 1, 300 do
    local k = {i}
    set(t, k, {i}); set(w, k, {i})
    if i % 3 == 0 then set(t, k, nil) end
    if i % 50 == 0 then collectgarbage() elseif i % 7 == 0 then
      collectgarbage("step") end
  end
  local s = 0
  for k, v in pairs(t) do
    assert(k[1] == v[1] and get(t, k) == v and get(w, k)[1] == k[1])
    s = s + k[1]
  end
  print(mode, s)
end
collectgarbage("incremental")

print(pcall(get, nil, keys[1]))
print(pcall(set, 1, print, 1))

-- a long string as a key is found by its text, not by its address
do
  local function get (t, k) return t[k] end
  local rawset, n = rawset, 0
  for i = 1, 200 do
    local t = rawset({x = 1}, ("k"):rep(50) .. i, i)
    n = n + (get(t, ("k"):rep(50) .. i) or 0)
  end
  print(n)
end
