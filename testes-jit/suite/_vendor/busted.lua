-- The part of busted and luassert that the specs in this directory use.
-- busted{REP = 3, "spec/a_spec.lua", ...}: runs the files; every test body runs
-- REP times (a change after the first run shows), one line of output each.
local REP
local ANY = {}   -- luassert.match._
package.preload["luassert.match"] = function() return {_ = ANY} end

local function show(v, seen, ind)
  if type(v) == "string" then return ("%q"):format(v) end
  if type(v) ~= "table" then return (tostring(v):gsub("0x%x+", "PTR")) end
  if seen[v] then return "<cycle>" end
  seen[v] = true
  local keys, out = {}, {}
  for k in next, v do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
    return tostring(type(a)) < tostring(type(b))
  end)
  for i, k in ipairs(keys) do out[i] = "[" .. show(k, seen) .. "]=" .. show(v[k], seen) end
  seen[v] = nil
  return "{" .. table.concat(out, ",") .. "}"
end

local function same(a, b, seen)
  if a == ANY or b == ANY then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return a == b or (a ~= a and b ~= b) end
  if a == b then return true end
  local mt = getmetatable(a)
  if type(mt) == "table" and mt == getmetatable(b) and mt.__eq then return a == b end
  seen = seen or {}
  if seen[a] == b then return true end
  seen[a] = b
  for k, v in next, a do
    local w = b[k]
    if w == nil and type(k) == "table" then
      for k2, v2 in next, b do if same(k, k2, seen) then w = v2 break end end
    end
    if not same(v, w, seen) then return false end
  end
  for k in next, b do if a[k] == nil and type(k) ~= "table" then return false end end
  return true
end

local function callable_error(f, want, plain)
  local ok, err = pcall(f)
  if ok then return false, "no error" end
  if want == nil then return true end
  if type(want) == "string" and type(err) == "string" then
    if err == want then return true end
    if not plain then return err:find(want) ~= nil, err end
    return err:gsub("^[^:]+:%d+: ", "") == want, err
  end
  return same(want, err), show(err, {})
end

local function matches(p, s) return (tostring(s):match(p)) ~= nil, s end
local check = {
  equal = function(a, b) return a == b end,
  same = function(a, b) return same(a, b) end,
  ["true"] = function(a) return a == true end,
  ["false"] = function(a) return a == false end,
  ["nil"] = function(a) return a == nil end,
  truthy = function(a) return not not a end,
  falsy = function(a) return not a end,
  error = function(f, want) return callable_error(f, want, true) end,
  error_matches = function(f, want) return callable_error(f, want) end,
  matches = matches,
  less = function(a, b) return a < b end,
  greater = function(a, b) return a > b end,
  near = function(a, b, eps) return math.abs(a - b) <= eps end,
  called = function(s, n) return s.calls == (n or 1) end,
  called_with = function(s, ...)
    for _, c in ipairs(s.args) do if same(c, table.pack(...)) then return true end end
    return false
  end,
}
for _, t in ipairs{"table", "string", "number", "function", "boolean", "userdata"} do
  check[t] = function(a) return type(a) == t end
end
local alias = {equals = "equal", errors = "error", match = "matches", Nil = "nil", Equal = "equal",
  True = "true", False = "false", Table = "table", String = "string", is_function = "function",
  Truthy = "truthy", Falsy = "falsy", has_error = "error", Error = "error", eq = "equal"}
local skip = {is = true, are = true, has = true, was = true, be = true, to = true, Is = true, Are = true,
  does = true}
local negate = {["not"] = true, no = true, Not = true, isnt = true}

local results
local function assertion(path)
  local neg, name = false, nil
  for w in path:gmatch("[^._]+") do
    if negate[w] then neg = not neg
    elseif not skip[w] or name then name = name and name .. "_" .. w or w end
  end
  name = name or "truthy"
  local f = check[name] or check[alias[name] or alias[path] or ""]
  if not f then error("busted.lua: no assertion " .. path, 3) end
  return function(...)
    local ok, info = f(...)
    if neg then ok = not ok end
    if not ok then
      local a = table.pack(...)
      for i = 1, a.n do a[i] = show(a[i], {}) end
      error({busted = path .. "(" .. table.concat(a, ", ") .. ")" .. (info and " " .. tostring(info) or "")}, 2)
    end
    return ...
  end
end
local function node(path)
  return setmetatable({}, {
    __index = function(_, k) return node(path == "" and k or path .. "." .. k) end,
    __call = function(_, a, ...)
      if path == "" then
        if not a then error((...) or "assertion failed!", 2) end
        return a, ...
      end
      return assertion(path)(a, ...)
    end})
end
local realassert = assert
local bassert = node("")
rawset(bassert, "spy", function(s)
  local function chain(neg)
    return setmetatable({}, {__index = function(t, k)
      if k == "was" or k == "is" then return t
      elseif k == "was_not" or k == "not" or k == "no" then return chain(not neg) end
      if k:find("^was_not_") then return chain(not neg)[k:sub(9)] end
      k = k:gsub("^was_", "")
      return function(...)
        if (check[k](s, ...)) == neg then error({busted = "spy " .. k}, 2) end
      end
    end})
  end
  return chain(false)
end)
local function newspy(f)
  local s = {calls = 0, args = {}}
  return setmetatable(s, {__call = function(_, ...)
    s.calls = s.calls + 1; s.args[s.calls] = table.pack(...)
    if f then return f(...) end
  end})
end
local stub = setmetatable({new = function() return newspy() end}, {__call = function(_, t, k)
  t[k] = newspy()
  return t[k]
end})
local spy = {new = newspy, on = function(t, k) t[k] = newspy(t[k]); return t[k] end}
bassert.spy = rawget(bassert, "spy")

-- the tests of one file: before_each and after_each of the blocks around a test
local function runfile(file)
  local env = _G
  local stack, npass, nfail = {{before = {}, after = {}, name = ""}}, 0, 0
  local function describe(name, f)
    stack[#stack + 1] = {before = {}, after = {}, teardown = {}, name = name}
    f()
    for _, g in ipairs(stack[#stack].teardown) do g() end
    stack[#stack] = nil
  end
  local function it(name, f)
    if not f then return end
    local last
    for _ = 1, REP do
      local ok, err = xpcall(function()
        for i = 1, #stack do for _, g in ipairs(stack[i].before) do g() end end
        f()
      end, function(e) return type(e) == "table" and e.busted or tostring(e) end)
      for i = #stack, 1, -1 do for _, g in ipairs(stack[i].after) do g() end end
      local r = ok and "ok" or "FAIL"
      local line = r .. "\t" .. stack[#stack].name .. ": " .. name .. (ok and "" or "\t" .. tostring(err):gsub("0x%x+", "PTR"))
      if ok then npass = npass + 1 else nfail = nfail + 1 end
      if line ~= last then print(line); last = line end
    end
  end
  local add = function(k) return function(f) local t = stack[#stack][k]; t[#t + 1] = f end end
  env.describe, env.context, env.it, env.test, env.pending = describe, describe, it, it, function() end
  env.insulate, env.expose = describe, describe
  env.before_each, env.after_each = add "before", add "after"
  env.setup, env.lazy_setup = function(f) f() end, function(f) f() end
  env.teardown, env.lazy_teardown = add "teardown", add "teardown"
  env.assert, env.spy, env.stub, env.finally = bassert, spy, stub, function() end
  package.loaded.luassert, package.loaded.busted = bassert, env
  stack[1].teardown = {}
  realassert(loadfile(file))()
  print(file, "passed " .. npass, "failed " .. nfail)
end

return function(o)
  REP = o.REP or 10
  for _, f in ipairs(o) do runfile(f) end
end
