-- fuzzgen_meta.lua SEED: random programs where objects change their metatables, classes get
-- and lose fields and metamethods, and fields come and go, in the middle of hot loops that
-- read them in all ways: by name, raw, by methods, operators, calls and 'getmetatable'
local seed = tonumber(arg[1]) or 1
math.randomseed(seed)
local R = math.random
local out = {}
local function w (...) out[#out + 1] = string.format(...) end
local function pick (t) return t[R(#t)] end

local allobjs = {"o", "p", "q", "u", "u", "a[i % 3 + 1]", "a[1]"}
local allvars = {"o", "p", "q", "u", "u"}
local objs, vars = allobjs, allvars
local classes = {"A", "B", "C"}
local fields = {"x", "y", "z", "k"}
local events = {"__add", "__call", "__len", "__eq", "__lt", "__tostring", "__concat", "__unm"}
local funcs = {
  __add = "function (u, v) return %d end",
  __call = "function (self, ...) local n, m = ...; return %d + select('#', ...) + (n or 0) end",
  __len = "function () return %d end",
  __eq = "function () return %d > 5 end",
  __lt = "function () return %d > 5 end",
  __tostring = "function () return 't%d' end",
  __concat = "function () return 'c%d' end",
  __unm = "function () return %d end",
}
local function num () return R(4) == 1 and string.format("%d.5", R(9)) or tostring(R(9)) end
local function value ()
  local r = R(12)
  if r <= 5 then return num() end
  if r <= 7 then return "i" end
  if r == 8 then return "nil" end
  if r == 9 then return "'s" .. R(3) .. "'" end
  if r == 10 then return "s" end
  if r == 11 then return "o.x" end
  return "true"
end

local expr = {
  function () return ("%s.%s"):format(pick(objs), pick(fields)) end,
  function () return ("rawget(%s, '%s')"):format(pick(objs), pick(fields)) end,
  function () return ("id(getmetatable(%s))"):format(pick(objs)) end,
  function () return ("getmetatable(%s) == %s"):format(pick(objs), pick(classes)) end,
  function () return ("%s:m%d(%s)"):format(pick(vars), R(2), num()) end,
  function () return ("%s + %s"):format(pick(objs), pick({pick(objs), num()})) end,
  function () return ("%s(%s)"):format(pick(vars), pick({"", "1", "1, 2", "i, 2, 3"})) end,
  function () return ("#%s"):format(pick(vars)) end,
  function () return ("%s == %s"):format(pick(objs), pick(objs)) end,
  function () return ("%s < %s"):format(pick(objs), pick(objs)) end,
  function () return ("name(%s)"):format(pick(objs)) end,
  function () return ("%s .. 'e'"):format(pick(objs)) end,
  function () return ("-%s"):format(pick(objs)) end,
  function () return ("rawequal(%s, %s)"):format(pick(objs), pick(objs)) end,
  function () return ("get(%s, %s)"):format(pick(objs), pick(objs)) end,
  function () return ("%s.%s"):format(pick(classes), pick(fields)) end,
}

local function when ()  -- (mostly in few turns, so that the loop is compiled before)
  local r = R(7)
  if r <= 2 then return ("i %% %d == %d"):format(R(3, 60), R(0, 2)) end
  if r <= 4 then return ("i == %d"):format(R(30, 180)) end
  if r == 5 then return "i > " .. R(20, 150) end
  return ("i %% 2 == %d"):format(R(0, 1))
end

local change
local function store (o) return ("%s.%s = %s"):format(o or pick(objs), pick(fields), value()) end
local kinds = {
  function () return store() end,
  function () return store() end,
  function () return ("%s.%s = nil"):format(pick(objs), pick(fields)) end,
  function () return ("rawset(%s, '%s', %s)"):format(pick(objs), pick(fields), value()) end,
  function () return ("setmetatable(%s, %s)"):format(pick(objs), pick(classes)) end,
  function () return ("setmetatable(%s, %s)"):format(pick(objs), pick(classes)) end,
  function () return ("setmetatable(%s, nil)"):format(pick(objs)) end,
  function () return store(pick(classes)) end,
  function ()
    local e = pick(events)
    return ("%s.%s = %s"):format(pick(classes), e, R(8) == 1 and "nil" or funcs[e]:format(R(9)))
  end,
  function ()
    return ("%s.__index = %s"):format(pick(classes), pick({"A", "B", "nil", "back"}))
  end,
  function ()
    return ("%s.__newindex = %s"):format(pick(classes), pick({"nil", "nil", "put", "side"}))
  end,
  function ()
    return ("%s.m%d = %s"):format(pick(classes), R(2),
      pick({"nil", "function (self, v) return self.x end",
            "function (self, v) self.y = v; return v end"}))
  end,
  function () return ("%s = %s"):format(pick(vars), pick(objs)) end,
  function ()
    return ("%s = setmetatable({%s = %s, %s = %s}, %s)"):format(pick(vars), pick(fields),
      value(), pick(fields), num(), pick(classes))
  end,
  function () return ("%s = {%s = i}"):format(pick(vars), pick(fields)) end,
}
local some = kinds
function change () return pick(some)() end
local function few (t, n)
  local r = {}
  for j = 1, n do r[j] = pick(t) end
  return r
end

-- few expressions in one function, so that the same one stands before and after a change
local pool
local function acc (ind)
  w("%sadd(%s)", ind, pick(pool))
end

local function around (ind)  -- (the same read before and after a change)
  local e = pick(pool)
  w("%sadd(%s)", ind, e)
  if R(4) == 1 then w("%s%s", ind, change())
  else w("%sif %s then %s end", ind, when(), change()) end
  w("%sadd(%s)", ind, e)
end

local function body (ind, n)
  for _ = 1, n do
    local r = R(10)
    if r <= 2 then acc(ind)
    elseif r <= 5 then around(ind)
    elseif r <= 7 then w("%sif %s then %s end", ind, when(), change())
    elseif r == 8 then w("%s%s", ind, R(2) == 1 and store() or change())
    elseif r == 9 then
      w("%sif %s then %s else %s end", ind, when(), change(), store())
    elseif R(4) > 1 then acc(ind)
    else w("%sif pcall(f%d, %s, i) then h = h + 1 end", ind, R(2), pick(objs)) end
  end
end

w("local h = 0")
w([[
local function id (m) return m and rawget(m, "id") or 0 end
local function add (v)
  local t = type(v)
  if t == "number" then h = (h * 31 + v * 2) %% 1000003
  elseif t == "string" then h = (h * 7 + #v) %% 1000003
  elseif t == "boolean" then h = (h * 3 + (v and 1 or 2)) %% 1000003
  else h = (h + #t) %% 1000003 end
end
local function name (o)
  local m = getmetatable(o)
  return m and rawget(m, '__tostring') and tostring(o) or "plain"
end
local function get (o, p) return rawget(o, "x") or rawget(p, "y") end
local function back (t, k) return #k end
local side = {}
local function put (t, k, v) rawset(t, k, v) end]])
w("local A, B, C, new")
w("local function f1 (o, i) return o.%s + o:m1(i) end", pick(fields))
w("local function f2 (o, i) o.%s = i; return o + o.%s end", pick(fields), pick(fields))
local nf = R(1, 3)
for f = 1, nf do
  if R(4) > 1 then  -- (two objects and few kinds of changes, so that they meet)
    vars = few(allvars, R(2)); some = few(kinds, R(3))
    if R(2) == 1 then vars = {"u"} end  -- (it is made in the loop)
    objs = few(allobjs, 1); objs[2] = vars[1]
  else vars, objs, some = allvars, allobjs, kinds end
  pool = {}
  for j = 1, R(1, 4) do pool[j] = pick(expr)() end
  w("local function run%d (a, o, p, q, s, n)", f)
  w("  for i = 1, n do")
  w("    local u = %s", pick{"q", "{1, 2}", "{i}", "new(i)", "{x = i, y = 1}", "setmetatable({3}, C)"})
  body("    ", R(2, 7))
  if R(3) == 1 then
    w("    for j = 1, 3 do"); body("      ", R(1, 3)); w("    end")
  end
  w("  end")
  w("end")
end
w("local function class (i)")
w("  local c = {id = i, x = i}")
for _, e in ipairs{"__add", "__call", "__lt", "__concat", "__unm"} do  -- (without: an error)
  w("  c.%s = %s", e, funcs[e]:format(R(9)))
end
if R(2) == 1 then w("  c.__len = %s", funcs.__len:format(R(9))) end
w("  c.__index = c; c.m1 = function (self, v) return v end")
w("  c.m2 = function (self, v) return self.%s end", pick(fields))
w("  return c")
w("end")
w("for r = 1, 6 do")
w("  A, B, C = class(1), class(2), class(3)")
vars, objs, some = allvars, allobjs, kinds
for _ = 1, R(0, 4) do
  local e = pick(events)
  w("  %s.%s = %s", pick(classes), e, funcs[e]:format(R(9)))
end
if R(3) == 1 then w("  setmetatable(B, A)") end
w("  new = function (i) return setmetatable({x = i, %s = %s}, %s) end", pick(fields), num(),
  pick({"A", "B", "i % 2 == 0 and A or B"}))
w("  local a = {new(1), new(2), new(3)}")
for f = 1, nf do
  w("  print(r, %d, h, pcall(run%d, a, %s, 's', %d))", f, f,
    pick{"new(4), new(5), new(6)", "a[1], a[2], a[3]", "a[1], a[1], new(5)"}, R(60, 250))
end
w("  h = h %% 1000")
w("end")
io.write((table.concat(out, "\n"):gsub("%%%%", "%%")), "\n")
