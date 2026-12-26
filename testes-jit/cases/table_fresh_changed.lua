-- while a constructor's fields are stored, a metamethod changes the new table behind its back
-- (the compiled stores take it for a fresh one: no metatable, not black, the field absent)
local events = {
  none = function() end,
  black = function() collectgarbage "generational"; collectgarbage(); collectgarbage() end,
  presentblack = function(t) t.b = 7; t.c = {}; collectgarbage "generational"; collectgarbage(); collectgarbage() end,
  marked = function() collectgarbage "incremental"; collectgarbage(); collectgarbage("step", 0) end,
  meta = function(t) setmetatable(t, {__newindex = function(t, k, v) rawset(t, k, v); rawset(t, "set_" .. k, true) end}) end,
  metanone = function(t) setmetatable(t, {}) end,
  present = function(t) t.b = 7; t.c = 8 end,
  presentmeta = function(t) t.b = 7; t.c = 8; setmetatable(t, {__newindex = error}) end,
  grown = function(t) for i = 1, 20 do t["g" .. i] = i end end,
  notable = function(_, n) assert(debug.setlocal(3, n, setmetatable({}, {__newindex = function(_, k, v) print(k, type(v)) end}))) end,
  number = function(_, n) assert(debug.setlocal(3, n, 5)) end,
}
local names = {"none", "black", "marked", "meta", "metanone", "present", "presentblack", "presentmeta", "grown", "notable", "number"}
local forms = {
  "return {a = 1, x = o.x, b = v, c = v}",
  "return {a = v, x = o.x, b = 'fresh-CHUNK', c = 5}",
  "return {x = o.x, b = nil, c = u, new_CHUNK = v}",
  "return {a = 1, x = o.x, b = {i}, c = 'fresh-CHUNK'}",
  "return {x = 1 + o, new_CHUNK = 'fresh', b = u, c = v}",
  "return {x = o.x, b = 6, c = nil}",
  "return {b = 6, c = o.n}",
  "return {b = 6, c = o.n, new_CHUNK = v}",
}
local N <const> = 12
for nf, form in ipairs(forms) do
  for _, name in ipairs(names) do
    collectgarbage "incremental"
    local on = 0   -- (the event comes at this call)
    local function event(_, key)
      on = on - 1
      local r = key ~= "n" and 1 or nil
      if on ~= 0 then return r end
      for n = 1, 20 do
        local k, t = debug.getlocal(2, n)
        if k == "(temporary)" and type(t) == "table" then events[name](t, n) break end
      end
      return r and 2
    end
    local o = setmetatable({}, {__index = event, __add = event})
    local id = nf .. name
    -- (in a function, and in a loop for the regions)
    local f, loop = load(([[local o = ...
      local function f(v, u, i) FORM end
      return f, function(n, out) local v, u; for i = 1, n do v = {i} FORM end end]]):gsub("FORM", form, 1):gsub("FORM", (form:gsub("return", "out[i] ="))):gsub("CHUNK", id))(o)
    loop(N, {}); loop(N, {}); loop(N, {})
    local out = {}
    for k, run in ipairs { function(r) r[1] = f({99}, nil, 5) end, function(r) loop(N, r) r[1] = r[7] or r[1] end } do
      on = k == 1 and 1 or 7
      local r = {}
      local ok, e = pcall(run, r)
      out[#out + 1] = tostring(e):gsub("^[^:]*:%d+: ", "")
      collectgarbage "step"; collectgarbage()
      for i = 1, 50 do r[i + 20] = {"other" .. i} end
      local t = r[1]
      if type(t) == "table" then
        for _, x in ipairs { "a", "b", "c", "new_" .. id, "set_b", "set_c", "g20" } do
          local y = rawget(t, x)
          out[#out + 1] = type(y) == "table" and "{" .. tostring(y[1] and (type(y[1]) == "table" and y[1][1] or y[1])) .. "}" or tostring(y)
        end
      else out[#out + 1] = tostring(t) end
    end
    print(form, name, table.concat(out, " "))
  end
end
collectgarbage "incremental"
