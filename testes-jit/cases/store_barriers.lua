-- each kind of store puts a new object into an old (black) table: the collector must hear of it
-- (generational mode: a table that lived two collections is black, what is new is white)
local N <const> = 100
local forms = {
  "t[i] = v", "t[1] = v", "t.x = v", "t[k] = v", "t[300] = v", "t[key] = v", "t[f] = v", "t[300] = 'fresh-CHUNK-300'", "t[f] = 'fresh-CHUNK-f'", "_ENV.x = v", "_ENV.x = 'fresh-CHUNK-e'", "_ENV[k] = v",
  "t[i] = 'fresh-CHUNK-i'", "t[1] = 'fresh-CHUNK-1'", "t.x = 'fresh-CHUNK-x'", "t[k] = 'fresh-CHUNK-k'",
  "t[key] = 'fresh-CHUNK-key'", "t.new_CHUNK = v", "t.new_CHUNK = i", "t.new_CHUNK = 'fresh-CHUNK-n'",
  "t[1], t.x, t[i] = v, v, v", "table.insert(t, v)", "t[#t + 1] = v", "rawset(t, 1, v)", "rawset(t, key, v)",
  "t.x = 1; t.x = v", "setmetatable(t, v)", "t.a[1] = v; t.a.x = v",
  "local r = t.x; t.x = v", "local r = t.new; t.x = v", "local r = t.x; t.x = 'fresh-CHUNK-x'", "t.x = 'fresh-CHUNK-x'; t.new = 'fresh-CHUNK-n'",
}
-- (the last one: tables of two layouts)
local shapes = {"{x = 1, new = 2, a = {1, 2, x = 3}, 1, 2, 3, [300] = 4}", "{x = true, a = {true, x = true}, true, true, true}", "{a = {}}", "{x = true, a = {}}"}
-- how the tables became black: two collections; the same, then a store and one more; the middle of marking
local ages = {
  old = function() collectgarbage "generational"; collectgarbage(); collectgarbage() end,
  touched = function(tabs) collectgarbage "generational"; collectgarbage(); collectgarbage() for i = 1, N do tabs[i].a[3] = {} tabs[i].o = {} end collectgarbage "step" end,
  marking = function(_, steps) collectgarbage "incremental"; collectgarbage() for _ = 1, 5 + steps do collectgarbage("step", 0) end end,
}
local function test(nr, form, sn, age, get)
  local tabs, id = {}, nr .. "x" .. sn .. age:sub(1, 1) .. #get
  local mk = load("return function() return " .. shapes[sn] .. " end")()
  for i = 1, N do tabs[i] = mk(); if sn == 4 and i % 2 == 0 then tabs[i].new, tabs[i].w, tabs[i].y = 1, 2, 3 end tabs[i].i = i end
  ages[age](tabs, nr % 9)
  collectgarbage "stop"
  local V = {}
  for i = 1, N do V[i] = {"v" .. i, n = i} end
  -- (the constants of a new chunk are new objects too)
  local f = load((([[local T, V, k, key, table, rawset, setmetatable, rawget = ...
    return function(a, b)
      for i = a, b do
        local _ENV = GET; local t = _ENV; local f = 2.0; local v = V[i]
        FORM
      end end]]):gsub("GET", get):gsub("FORM", form):gsub("CHUNK", id)))(tabs, V, 2, "x", table, rawset, setmetatable, rawget)
  for i = 1, N, 10 do f(i, i + 9) end
  f, V = nil
  collectgarbage "restart"
  collectgarbage "step"; collectgarbage "step"
  local n = {}
  for i = 1, 200 do n[i] = {"other" .. i} end   -- (memory given back is used again)
  local out = {}
  local function show(v)
    if type(v) ~= "table" then return tostring(v) end
    return v.n and v[1] and "{" .. v.n .. " " .. tostring(v[1]) .. "}" or "{" .. show(v[1]) .. "}"
  end
  for _, i in ipairs { 1, 55, N } do
    local t = tabs[i]
    for _, x in ipairs { 1, 2, 3, 4, i, 300, "x", "a", "new_" .. id } do out[#out + 1] = show(t[x]) end
    out[#out + 1] = show(t.a.x) .. show(getmetatable(t))
  end
  print(form, age, table.concat(out, " "))
end
for nr, form in ipairs(forms) do
  for sn = 1, #shapes do
    for _, age in ipairs { "old", "touched", "marking" } do
      test(nr, form, sn, age, "T[i]"); test(nr, form, sn, age, "rawget(T, i)")
    end
  end
end
collectgarbage "incremental"
