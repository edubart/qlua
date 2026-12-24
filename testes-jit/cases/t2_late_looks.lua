-- fields and items that are only tested; late one of the tables has no such key, false, a metatable or another layout
local layouts
layouts = {
  same = function() return {x = 3, y = "k", 1, "k", 3} end,
  none = function() return {y = 1} end,
  no = function() return {x = false, y = false, false, false, false} end,
  meta = function(t) return setmetatable(t or {}, {__index = function(t, k) return k == "x" or k == 1 end}) end,
  class = function() return setmetatable({}, {__index = {x = 5, y = "k", 2, "k"}}) end,
  chain = function() return setmetatable({}, {__index = setmetatable({}, {__index = {x = 5, y = "l", 2, "l"}})}) end,
  plain = function() return setmetatable({}, {}) end,
  size = function() return {x = 1, y = "k", a = 1, b = 2, c = 3, d = 4, e = 5, [1] = 1, [2] = "k", [90] = 1} end,
  gone = function() local t = {x = 3, y = "k", 1, 2} t.x, t.y, t[1], t[2] = nil return t end,
  hole = function() local t = {x = 3, y = "k", 1, "k", 3} t.x, t.y, t[1], t[2] = nil return layouts.meta(t) end,
  hole2 = function() local t = {x = 3, y = "k", 1, "k", 3} t.x, t.y, t[1], t[2] = nil return setmetatable(t, {__index = {y = "k", [2] = false}}) end,
  hole3 = function() local t = {x = 3, y = "k", 1, "k", 3} t.x, t[1] = nil return layouts.meta(t) end,
  long = function() return {x = 1.5, y = ("k"):rep(50), 1.5, ("k"):rep(50)} end,
  notable = function() return 7 end,
}
local names = {"same", "none", "no", "meta", "class", "chain", "plain", "size", "gone", "hole", "hole2", "hole3", "long", "notable"}
local tests = {"if KEY then", "if not KEY then", "if KEY == nil then", "if KEY ~= nil then", "if KEY == 'k' then", "if KEY ~= 'k' then"}
local keys = {"t.x", "t.y", "t[1]", "t[2]", "t[j]", "t[name]"}
local function call(f, X) local ok, a, b = pcall(f, X, 30) return ok and a .. "," .. b or "error" end
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
for first = 1, 3 do  -- the tables are plain ones, without the keys, or objects of a class
  local mt = first == 3 and {__index = {x = 5, y = "k", 2, "k"}} or nil
  local make = first == 1 and layouts.same or function() return setmetatable({z = 1}, mt) end
  for _, test in ipairs(tests) do
    for _, key in ipairs(keys) do
      for kept = 0, 2 do  -- is the table in a register, since it was used before?  2: a function without a loop
        local f = load((kept == 2 and [[local name = "x"
          local function g(t, j) TEST return 1, j end return 0, 1 end
          return function(T, n)
            local a, b, g = 0, 0, g
            for i = 1, n do local x, y = g(T[i], i % 2 + 1); a = a + x; b = b + y end
            return a, b
          end, g]] or [[local name = "x"
          return function(T, n)
            local a, b = 0, 0
            for i = 1, n do
              local t, j = T[i], i % 2 + 1
              USE
              TEST a = a + 1 else b = b + i end
            end
            return a, b
          end]]):gsub("USE", kept == 1 and "if t.y == 9 then a = a + 9 end; b = b + (t.z or 1)" or ""):gsub("TEST", (test:gsub("KEY", key))), "=f")
        local g
        f, g = f()
        if g then for i = 1, 90 do g(make(), i % 2 + 1) end end
        local out = {}
        for _, late in ipairs(names) do
          local T = {}
          for i = 1, 30 do T[i] = make() end
          f(T, 30); f(T, 30); f(T, 30)
          T[17] = layouts[late](); T[24] = T[17]
          if g then deep(10); out[#out + 1] = tostring(pcall(g, T[17], 1)) .. tostring(select(2, pcall(g, T[17], 2))):sub(-1) end
          deep(10); out[#out + 1] = call(f, T)
          T[17], T[24] = make(), make()
          deep(10); f(T, 30)
        end
        print(first, test, key, kept, table.concat(out, " "))
      end
    end
  end
end
