-- a loop stores into a field of plain tables; late one of them is a class whose method of that name compiled calls know: they must see the change
local function deep(n) if n > 0 then return 1 + deep(n - 1) end return 0 end
local function use(o, n) local s = 0 for i = 1, n do s = s + o:x(i) end return s end
local function what(f, ...) local ok, r = pcall(f, ...) return ok and tostring(r) or (r:gsub("^[^:]*:%d+: attempt to ", "")) end
local first = {function() return 1 end, function() return 1.5 end, function() return "s" end, function() return {} end, function() return true end, function() return print end}
local stores = {
  "c.x = i", "c.x = i * 0.5", "c.x = 7", "c.x = 'k'", "c.x = v", "c.x = nil", "c.x = false", "c.x = c.y", "c.x = i; c.y = i", "c.y = i; c.x = i * 0.5", "s = s + c.y; c.x = i", "s = s + c.y; c.x = i * 0.5",
  "s = s + c.y; c.x = v", "s = s + c.y; c.x = 7", "s = s + c.y; c.x = c.z", "local w = c.y; c.y = w + 1; c.x = w", "c[k] = i", "c[k] = i * 0.5", "c[k] = v", "c.z.x = i", "c.z.x = i * 0.5", "c.z.x = v",
}
for _, body in ipairs(stores) do
  local out = {}
  for kind, old in ipairs(first) do
    for same = 0, 1 do  -- the value: a number, or another method
      local v = same == 0 and 8 or function(self, i) return -self.n end
      local f = load("local v, k = ...; return function(T) local s = 0; for i = 1, #T do local c = T[i]; " .. body .. " end return s end", "=s")(v, "x")
      for way = 0, 2 do  -- warmed up with its field in the class, one up; or all in one table
        local T = {}
        for i = 1, 40 do T[i] = {x = old(), y = 1, z = {x = old(), y = 2}} end
        for _ = 1, 4 do f(T) end
        local c = {x = function(self, i) return self.n + i end, y = 1, z = {y = 2}}
        c.__index = c
        local o = setmetatable({n = 2}, way == 1 and {__index = setmetatable({}, c)} or c)
        if way == 2 then c.z = c end
        local a = what(use, o, 60)
        T[35] = c; deep(12)
        what(f, T); deep(12)
        out[#out + 1] = a .. "/" .. what(use, o, 60) .. "/" .. type(c.x)
      end
    end
  end
  local n = {} for _, x in ipairs(out) do n[x] = (n[x] or 0) + 1 if n[x] == 1 then n[#n + 1] = x end end
  for i, x in ipairs(n) do n[i] = x .. " x" .. n[x] end
  print(body, table.concat(n, "; "))
end
