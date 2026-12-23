-- Fennel, a Lisp that compiles to Lua: 7000 lines of generated Lua.  Its own
-- tests, which compile and load hundreds of small programs, and the compilation
-- of these files.
local dir = "../_vendor/fennel/"
package.path = dir .. "?.lua;" .. package.path
local fennel = require "fennel"
fennel.path = dir .. "?.fnl"
fennel["macro-path"] = dir .. "?.fnl;" .. dir .. "?.fnlm"
table.insert(package.searchers, fennel.searcher)

-- the part of its test library 'faith' that they use
local function equal(x, y)
  if x == y then return true end
  if type(x) ~= "table" or type(y) ~= "table" then return false end
  for k, v in pairs(x) do if not equal(v, y[k]) then return false end end
  for k in pairs(y) do if x[k] == nil then return false end end
  return true
end
local checked, t = 0, {}
local function check(ok, msg, ...)
  checked = checked + 1
  if not ok then error(string.format(...) .. " " .. tostring(msg or ""), 3) end
end
t.is = function(v, msg) check(v, msg, "expected a true value") end
t["="] = function(e, g, msg) check(equal(e, g), msg, "expected %s, got %s", fennel.view(e), fennel.view(g)) end
t["not="] = function(e, g, msg) check(not equal(e, g), msg, "not expected %s", fennel.view(e)) end
t["<"] = function(a, b, msg) check(a < b, msg, "expected less") end
t.match = function(p, s, msg) check(tostring(s):match(p), msg, "expected match of %s, got %s", p, tostring(s)) end
t["not-match"] = function(p, s, msg) check(not tostring(s):match(p), msg, "expected no match of %s in %s", p, s) end
t.identical = function(a, b, msg) check(rawequal(a, b), msg, "expected the same") end
t.error = function(p, f, msg)
  local ok, e = pcall(f)
  e = type(e) == "string" and e or fennel.view(e)
  check(not ok and e:match(p), msg, "expected error %s, got %s", p, e)
end
package.loaded["test.faith"] = t

local function sum(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 ~ s:byte(i)) & 0xffffffffffff end
  return h
end
local SKIP = {["test-with-open"] = true,   -- (runs a shell)
  ["test-nest"] = true, ["test-read-only"] = true, ["test-macro-path"] = true,   -- (need its source tree)
  ["test-relative-filename"] = true, ["test-lambda"] = true, ["test-suggestions"] = true, ["test-include"] = true}
for _, name in ipairs{"core", "macro", "loops", "parser", "fennelview", "failures", "quoting", "mangling", "misc"} do
  local f = assert(io.open(dir .. "test/" .. name .. ".fnl"))
  local src = f:read("a"); f:close()
  local code = fennel.compileString(src, {filename = name, allowedGlobals = false})
  print(name, "compiled", #src, #code, sum(code))
  local tests, names = require("test." .. name), {}
  for k, v in pairs(tests) do
    if k:find("^test") and not SKIP[k] then names[#names + 1] = k end
  end
  table.sort(names)
  for _, k in ipairs(names) do
    local n = checked
    if tests.setup then tests.setup() end
    local ok, err = pcall(tests[k])
    if tests.teardown then tests.teardown() end
    print(name, k, checked - n, ok and "ok" or "FAIL " .. tostring(err):gsub("0x%x+", "PTR"))
  end
end
