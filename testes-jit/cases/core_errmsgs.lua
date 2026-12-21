-- runtime errors raised from compiled code at every kind of instruction, names and lines
local T = {}
local up = nil
local cases = {
  function(a) return a.x.y end,
  function(a) local t = {} return t.x.y end,
  function(a) return up.f end,
  function(a) return T.missing.z end,
  function(a) return glob_undefined.x end,
  function(a) glob_undefined() end,
  function(a) local t = {} t.m() end,
  function(a) local t = {} t:m() end,
  function(a) return a + {} end,
  function(a) return #a end,
  function(a) return -a end,
  function(a) return a .. {} end,
  function(a) return a < {} end,
  function(a) return {} < {} end,
  function(a) return a <= 1 end,
  function(a) return 1 < a end,
  function(a) return a & 1.5 end,
  function(a) return a | "x" end,
  function(a) return 1 // 0 end,
  function(a) local z = 0 return a % z end,
  function(a) local t = setmetatable({}, {__index = function(t, k) return k.y end}) return t.q end,
  function(a) a[nil] = 1 end,
  function(a) local t = {} t[0/0] = 1 end,
  function(a) local t = {} t[nil] = 1 end,
  function(a) local x <close> = 42 end,
  function(a) for i = 1, a do end end,
  function(a) local s = "x" return s.y.z end,
  function(a) return math.floor({}) end,
  function(a) return (a)() end,
  function(a) return T[a][1] end,
  function(a) local b = a; return b.c end,
  function(a) up = up + 1 end,
  function(a) return ("x"):bad() end,
  function(a) return 2^53 | 0 end,
  function(a) return 1e100 // 1 | 0 end,
  function(a) return "1.5" | 0 end,
  function(a) return "abc" + 1 end,
  function(a) return 1 + "abc" end,
  function(a) return a.b.c.d end,
  function(a) error(setmetatable({}, {__tostring = function() return "custom" end})) end,
  function(a) error("lvl2", 2) end,
  function(a) return string.rep("x", -1):bad() end,
  function(a) local t = {} for k, v in t do end end,
  function(a) for k, v in pairs(nil) do end end,
  function(a) return select(0) end,
}
for rep = 1, 3 do
  for i, f in ipairs(cases) do
    for k = 1, 30 do
      local ok, e = pcall(f, nil)
      if k == 30 and rep == 3 then print(i, ok, tostring(e)) end
    end
    local ok, e = xpcall(f, debug.traceback, nil)
    if rep == 3 then print(e) end
  end
end
