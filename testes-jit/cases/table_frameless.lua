-- M6 table track: frameless get/set stencils (slow paths tail-called into
-- luaJ_h_tabslow, which redoes the instruction), inline run-time
-- short-string keys in GETTABLE/SETTABLE, array-part nil reads without a
-- metatable, the tail-called GC barrier; run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

case("tf.strkeys", function()
  local t = {alpha = 1, beta = 2}
  local keys = {"alpha", "beta", "gamma", "alpha", "delta"}
  local r = {}
  for i = 1, #keys do
    local k = keys[i]
    t[k] = (t[k] or 0) + 10   -- new keys, existing keys
    r[#r + 1] = tostring(t[k])
  end
  t.beta = nil                -- dead key: present with no value
  r[#r + 1] = tostring(t[keys[2]])
  t[keys[2]] = 7              -- revive a dead key (slow path)
  r[#r + 1] = tostring(t.beta)
  local long = string.rep("x", 50)  -- long string: generic path
  t[long] = 3
  r[#r + 1] = tostring(t[long]) .. tostring(t[string.rep("x", 50)])
  return table.concat(r, ",")
end)

case("tf.strkeys_mt", function()
  local log = {}
  local proto = {inherited = "p"}
  local t = setmetatable({own = 1}, {
    __index = function (_, k) log[#log + 1] = "i:" .. k; return proto[k] end,
    __newindex = function (tt, k, v) log[#log + 1] = "n:" .. k; rawset(tt, k, v) end})
  local ks = {"own", "inherited", "absent", "own"}
  for i = 1, #ks do log[#log + 1] = tostring(t[ks[i]]) end
  t[ks[1]] = 2              -- existing: no __newindex
  t[ks[3]] = 3              -- absent: __newindex
  t.own = nil
  t[ks[1]] = 4              -- dead key with __newindex: metamethod
  local s = "abc"
  local m = "len"
  log[#log + 1] = tostring(s[m](s))   -- string: no table, string metatable
  return table.concat(log, ",")
end)

case("tf.array_nil", function()
  local t = {1, 2, nil, 4}
  local r = {}
  for i = 0, 6 do r[#r + 1] = tostring(t[i]) end
  r[#r + 1] = tostring(t[3]) .. tostring(t[-1]) .. tostring(t[1.0])
  local mt = setmetatable({10, nil, 30}, {__index = function (_, k) return k * 100 end})
  for i = 1, 4 do r[#r + 1] = tostring(mt[i]) end
  r[#r + 1] = tostring(mt[2]) -- GETI on an empty slot with __index
  return table.concat(r, ",")
end)

case("tf.seti_newindex", function()
  local seen = {}
  local t = setmetatable({1, nil, 3}, {__newindex = function (tt, k, v)
    seen[#seen + 1] = k; rawset(tt, k, v * 2) end})
  t[1] = 11; t[2] = 22; t[3] = 33; t[5] = 55
  local i = 2
  t[i] = 9                    -- now present: no metamethod
  return table.concat(seen, ","), t[1], t[2], t[3], t[5]
end)

case("tf.errors", function()
  local r = {}
  local function try(f) local ok, e = pcall(f); r[#r + 1] = tostring(e) end
  local n = nil
  local k = "key"
  try(function () return n[1] end)
  try(function () return n[k] end)
  try(function () n[k] = 1 end)
  try(function () n[3] = 1 end)
  try(function () local t = {}; t[0/0] = 1 end)
  try(function () local t = {}; t[nil] = 1 end)
  return table.concat(r, " | ")
end)

case("tf.barrier", function()
  -- store fresh (white) objects into an old (black) table across GC steps
  local keep = {}
  for i = 1, 64 do keep[i] = false end
  local names = {}
  for i = 1, 16 do names[i] = "f" .. i; keep[names[i]] = false end
  collectgarbage("collect")
  collectgarbage("incremental")
  for round = 1, 30 do
    for i = 1, 64 do keep[i] = {round, i} end
    for i = 1, 16 do keep[names[i]] = {round} end
    keep.f1 = {round}
    collectgarbage("step", 0)
  end
  collectgarbage("collect")
  local s = 0
  for i = 1, 64 do s = s + keep[i][1] + keep[i][2] end
  for i = 1, 16 do s = s + keep[names[i]][1] end
  return s + keep.f1[1]
end)

case("tf.hook_in_slowpath", function()
  -- a hook set from a metamethod: the slow path must leave compiled code
  local cnt = 0
  local t = setmetatable({}, {__index = function (_, k)
    debug.sethook(function () cnt = cnt + 1 end, "l"); return k end})
  local s = 0
  local k = "z"
  for i = 1, 3 do
    local v = t[k]
    s = s + #v
    debug.sethook()
  end
  return s, cnt > 0
end)
