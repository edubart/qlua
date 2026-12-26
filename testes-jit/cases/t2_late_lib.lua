-- library calls that get a compiled version, late with other arguments, another function or a hook
local bodies = {
  "r = math.ceil(x)", "r = math.floor(x)", "r = math.type(x)", "r = type(x)", "r = string.len(x)", "r = x:len()", "r = string.byte(x)", "r = string.byte(x, 1)",
  "r = select(x, 1, 2, 3)", "r = select(x, ...)", "local a, b = select(x, ...); r = b", "r = select('#', ...)", "r = math.abs(x)", "r = math.deg(x)",
  "r = table.remove(x)", "table.remove(x)", "r = table.remove(x); if r == nil then n = n + 1 end", "r = table.unpack(x)", "r = rawget(x, 1)", "rawset(x, 1, i); r = x[1]", "rawset(x, 'k', i); r = x.k",
  "r = setmetatable(x, mt)", "r = getmetatable(x)", "r = tostring(x)", "r = rawequal(x, i)", "r = rawlen(x)", "r = #x", "r = next(x)", "r = math.max(x, i)", "r = x // 1", "r = x < i", "r = x < 3", "r = x > 3", "r = x <= 3", "r = x >= 3", "if x > 3 then r = i end", "if x <= 3 then r = i end", "if x >= 3 then r = i end", "r = x + i",
  "r = math.random(x) <= 100", "r = math.random() < x", "r = math.random(1, x) <= 100", "table.insert(x, i); r = #x",
}
local values = {
  int = {"3", {"2.5", "'7'", "nil", "0", "-1", "math.mininteger", "{}", "'x'"}}, flt = {"2.5", {"3", "0/0", "2^70", "-0.0", "'2.5'", "nil"}},
  str = {"'abc'", {"''", "12", "1.5", "nil", "{}", "('long'):rep(20)"}},
  tab = {"{1, 2, 3, 4, 5, 6, 7, 8}", {"{}", "{1}", "{1, nil, 3}", "{nil, 2}", "{[1] = 1}", "{[0] = 1}", "{[2] = 2, k = 1}", "setmetatable({}, {__len = function() return 2 end, __index = function(_, k) return k end})", "'str'", "nil"}},
}
local mt = {}
local function show(v) return type(v) == "table" and "T" .. #v or type(v) == "function" and "F" or (tostring(v):gsub("^[^:]*:%d+: ", ""):gsub("%f[%w]0[x0]%x%x%x%x+", "@")) end
-- a call of a function that sets a hook, or puts another function in the place of the library's, comes between
local events = {
  hook = function() debug.sethook(function() end, "", 1) end, unhook = function() debug.sethook() end,
  replaced = function(lib) for _, l in ipairs { lib, lib.math, lib.string, lib.table } do for k, f in pairs(l) do if type(f) == "function" and k ~= "tostring" then l[k] = function(...) return 42 end end end end end,
}
local function copy() local t = {}
  for k, v in pairs(_G) do t[k] = v end
  for _, k in ipairs { "math", "string", "table" } do t[k] = {} for n, f in pairs(_G[k]) do t[k][n] = f end end
  return t end
for _, body in ipairs(bodies) do
  for _, kind in ipairs { "int", "flt", "str", "tab" } do
    local first, late = values[kind][1], values[kind][2]
    local out = {}
    local function run(name, event, v)
      local lib = copy(); lib.mt = mt
      local f = load(([[local X, event = ...
        return function(from, n, ...)
          local r, n_ = 0, 0; local n0, n = n, 0
          for i = from, n0 do local x = X[i]; if i == 40 then event() end BODY end
          return r, n end]]):gsub("BODY", body), "=f", "t", lib)
      local X = {}
      for i = 1, 60 do X[i] = load("return " .. first)() end
      if name ~= "first" and v ~= nil or name == "late" then X[43] = v; X[51] = v end
      f = f(X, function() if event then event(lib) end end)
      local ok, r, n = pcall(f, 1, 36, 5, 6, 7, 8)
      if not ok and name ~= "first" then return end
      pcall(f, 25, 36, 5, 6, 7, 8)   -- (after errors: a correct call first)
      for from = 37, 55, 6 do ok, r, n = pcall(f, from, from + 5, 5, 6, 7, 8); out[#out + 1] = name .. " " .. show(r) .. " " .. tostring(n) .. " " .. show(X[43]) end
      debug.sethook()
      return true
    end
    if run("first") and pcall(run, "first") then
      for _, e in ipairs { "hook", "unhook", "replaced" } do run(e, events[e]) end
      for _, l in ipairs(late) do run("late", nil, load("return " .. l)()) end
    end
    print(body, kind, table.concat(out, "; "))
  end
end
