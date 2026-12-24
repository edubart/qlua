-- objects of a list whose metatable, or that of numbers or strings, changes late
local src = [[
  local X, event, new, C, D, late = ...
  return function(from, n)
    local r, s, a, b, c = 0, 0, 1, 0.5, "abc"
    for i = from, n do
      local o = X[i]
      if i == 40 then event() end
      BODY
    end
    return r, s, a, b end]]
local bodies = {
  "r = o:get()", "r = o:get() + o:get()", "r = o.k", "r = o.name", "r = o + 1", "r = o + o", "r = 1 - o", "r = -o", "r = #o", "r = o .. 'x'", "r = o < o", "r = o <= X[1]", "r = o == X[1]", "r = o(i)", "r = o[1]", "r = o[i]", "o.new = i; r = rawget(o, 'new')", "o[1] = i; r = rawget(o, 1)",
  "a = a + i; r = a", "b = b * 0.5; r = b", "a = a + 1; r = a < i", "r = a + b", "r = i.x", "r = (i).y", "r = c:len()", "r = c:upper()", "r = c:byte()", "r = c.len", "r = #c", "r = late(o)", "r = late(o) + late(o)",
  "r = setmetatable({v = i}, C):get()", "local q = setmetatable({}, C); q.v = i; r = q:get()", "local q = setmetatable({v = i}, late(o) and C); r = q.v", "r = getmetatable(o) == C",
  "for k, v in pairs(o) do s = s + 1 end", "local q = o; while q do r = q.v; q = q.next end",
}
local events = {
  none = "",
  method = "C.get = function() return 'new' end; D.get = C.get", nomethod = "C.get, D.get = nil", fieldmethod = "for i = 40, 60 do X[i].get = function() return 'own' end end", cmethod = "C.get = type; D.get = type", tabmethod = "C.get = setmetatable({}, {__call = function() return 'called' end})",
  moremt = "for i = 1, 40 do C['f' .. i] = i; D['f' .. i] = i end", noindex = "C.__index, D.__index = nil", indexfn = "C.__index = function(_, k) return k end; D.__index = C.__index", indextab = "C.__index = {get = function() return 'tab' end, k = 5}; D.__index = C.__index", indexnum = "C.__index, D.__index = 5, 5",
  ops = "for _, m in ipairs { 'add', 'sub', 'unm', 'len', 'concat', 'lt', 'le', 'eq', 'call' } do C['__' .. m] = function() return 'op2' end end", noops = "for _, m in ipairs { 'add', 'sub', 'unm', 'len', 'concat', 'lt', 'le', 'eq', 'call', 'newindex' } do C['__' .. m] = nil end", cops = "C.__add = rawequal; C.__len = type; C.__unm = type",
  swap = "for i = 40, 60 do setmetatable(X[i], D) end", nomt = "for i = 40, 60 do setmetatable(X[i], nil) end", mixed = "for i = 40, 60, 2 do setmetatable(X[i], D) end", nontable = "for i = 45, 60 do X[i] = i % 2 == 0 and 7 or 'str' end",
  nummt = "debug.setmetatable(0, {__index = function(_, k) return k end})", nummt2 = "debug.setmetatable(0, {__index = {x = 'numx'}, __add = function() return 'never' end})", strmt = "getmetatable('').__index = {len = function() return 'mylen' end, upper = function(s) return s end}", strmt2 = "getmetatable('').__index = function(_, k) return function() return k end end", strfn = "string.len = function() return -1 end; string.byte = string.len; string.upper = string.len", strmore = "for i = 1, 40 do string['f' .. i] = i end", nostr = "debug.setmetatable('', nil)", strobj = "debug.setmetatable('', {__index = {len = rawlen}, __len = 5})",
}
local gsub, names = string.gsub, {}
for k in pairs(events) do names[#names + 1] = k end
table.sort(names)
local strmt, strindex = getmetatable "", {}
for k, v in pairs(string) do strindex[k] = v end
local function restore()
  debug.setmetatable("", strmt); strmt.__index = string; debug.setmetatable(0, nil)
  for k in pairs(string) do string[k] = nil end
  for k, v in pairs(strindex) do string[k] = v end
end
local function show(v) return type(v) == "table" and "T" or type(v) == "function" and "F" or (gsub(tostring(v), "^[^:]*:%d+: ", "")) end
for _, body in ipairs(bodies) do
  for _, name in ipairs(names) do
    local C = {k = 3, name = "C"}; C.__index = C
    function C:get() return self.v end
    local function v(x) return type(x) == "table" and x.v or x end
    C.__add = function(a, b) return v(a) + v(b) end; C.__sub = function(a, b) return v(a) - v(b) end; C.__unm = function(a) return -v(a) end
    C.__len = function(a) return a.v end; C.__concat = function(a, b) return "cat" end; C.__lt = function(a, b) return v(a) < v(b) end
    C.__le = function(a, b) return v(a) <= v(b) end; C.__eq = function(a, b) return v(a) == v(b) end; C.__call = function(a, i) return a.v + i end
    C.__newindex = function(t, k, x) rawset(t, k, x + 1) end
    local D = {get = function(self) return -self.v end, extra = 1, __add = function() return "D" end}; D.__index = D
    local X = {}
    for i = 60, 1, -1 do X[i] = setmetatable({v = i, next = i % 5 > 0 and X[i + 1] or nil}, C) end
    local f = load((src:gsub("BODY", function() return body end)), "=f")(X, function() load("local X, C, D = ...; " .. events[name])(X, C, D) end, nil, C, D, function(o) return o.v end)
    local out = {}
    if body:find "i%)?%.[xy]" then debug.setmetatable(0, {__index = {x = 1, y = 2}}) end
    f(1, 36); f(1, 36); f(30, 36)
    for from = 37, 55, 6 do
      local ok, r, s, a, b = pcall(f, from, from + 5)
      debug.setmetatable("", strmt)
      out[#out + 1] = show(r) .. "," .. tostring(s) .. "," .. tostring(a) .. "," .. tostring(b)
    end
    restore()
    print(body, name, table.concat(out, " "))
  end
end
