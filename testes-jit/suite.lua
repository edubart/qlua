-- testes-jit/suite.lua: run a SUBSET of the upstream suite (testes/*.lua)
-- in the same environment that testes/all.lua creates, so that each file
-- can run in its own process (gate.sh 'split' cells run files in parallel).
--
-- usage (cwd must be the testes directory):
--   lua -W suite.lua [-soft] [-port] FILE.lua ...
--
-- It mirrors all.lua: same globals (_soft/_port/_nomsg/T/Message/ARG),
-- 'debug' hidden, os.setlocale"C", files loaded through string.dump/load
-- (with all.lua's 'strip' flags), tracegc active for every file after
-- main.lua, all.lua's checks on return values, and the final C-stack-level
-- check.  If all.lua gains a file this driver does not know, it fails loudly
-- (so the gate cannot silently lose coverage).

global <const> *
global _soft, _port, _nomsg, T, Message, ARG, deep, debug

local files = {}
_soft, _port, _nomsg = false, false, false
for i = 1, #arg do
  local a = arg[i]
  if a == "-soft" then _soft = true
  elseif a == "-port" then _port = true
  else files[#files + 1] = a
  end
end

-- how all.lua runs each file: "d" = dofile via dump/undump, "ds" = same
-- stripped, "o" = olddofile (plain), "gc" = plain loadfile, "big" =
-- coroutine-wrapped.  'ret' = value all.lua asserts on.
local HOW = {
  ["main.lua"] = {"d"}, ["gc.lua"] = {"gc"}, ["db.lua"] = {"d"},
  ["calls.lua"] = {"d", ret = "deep"}, ["strings.lua"] = {"o"},
  ["literals.lua"] = {"o"}, ["tpack.lua"] = {"d"},
  ["attrib.lua"] = {"d", ret = 27}, ["gengc.lua"] = {"d"},
  ["locals.lua"] = {"d", ret = 5}, ["constructs.lua"] = {"d"},
  ["code.lua"] = {"ds"}, ["big.lua"] = {"big"}, ["cstack.lua"] = {"d"},
  ["nextvar.lua"] = {"d"}, ["pm.lua"] = {"d"}, ["utf8.lua"] = {"d"},
  ["api.lua"] = {"d"}, ["memerr.lua"] = {"d"},
  ["events.lua"] = {"d", ret = 12}, ["vararg.lua"] = {"d"},
  ["closure.lua"] = {"d"}, ["coroutine.lua"] = {"d"}, ["goto.lua"] = {"ds"},
  ["errors.lua"] = {"d"}, ["math.lua"] = {"d"}, ["sort.lua"] = {"ds"},
  ["bitwise.lua"] = {"d"}, ["verybig.lua"] = {"ds", ret = 10},
  ["files.lua"] = {"d"},
}

-- Tables that a file makes only to run out of memory: the JIT does not make a table that
-- nobody needs.  There, each gets a use (T is there, and gives the memory limits)
local FORCED = {["locals.lua"] = 3}
local function forced (name)
  local f = assert(io.open(name))
  local s, n = f:read("a"), 0
  f:close()
  s = s:gsub("(local (%a) = {})( +%-%- %a+ a memory error)", function (new, x, note)
    n = n + 1
    return new .. "; " .. x .. "[1] = " .. x .. "; tostring(" .. x .. ")" .. note
  end)
  assert(n == FORCED[name])
  return load(s, "@" .. name)
end

-- self-check against all.lua's file list
do
  local f = assert(io.open("all.lua"))
  local src = f:read("a"); f:close()
  for name in src:gmatch("file%s*%(?%s*['\"]([%w_]+%.lua)['\"]") do
    if not HOW[name] then error("suite.lua: all.lua runs unknown file " .. name) end
  end
  for name in src:gmatch("report%s*%(?%s*['\"]([%w_]+%.lua)['\"]") do
    if not HOW[name] then error("suite.lua: all.lua runs unknown file " .. name) end
  end
end

if #files == 0 then
  local names = {}
  for k in pairs(HOW) do names[#names + 1] = k end
  table.sort(names)
  print(table.concat(names, " "))
  return
end

ARG = arg
T = rawget(_G, "T")
debug = nil
local msgs = {}
Message = function (m)
  if not _nomsg then print(m); msgs[#msgs + 1] = string.sub(m, 3, -3) end
end
assert(os.setlocale"C")
local random_x, random_y = math.randomseed()
print(string.format("random seeds: %d, %d", random_x, random_y))

local Cstacklevel = function () return 0 end
if T then
  Cstacklevel = function () local _, _, n = T.stacklevel(); return n end
end
local Cstack = Cstacklevel()
local tracegc_on = false

for _, name in ipairs(files) do
  local how = HOW[name] or error("suite.lua: unknown test file " .. name)
  if name ~= "main.lua" and not tracegc_on then
    require"tracegc".start(); tracegc_on = true
  end
  print("\n***** FILE '" .. name .. "'*****")
  local c0 = os.clock()
  local res
  if how[1] == "d" or how[1] == "ds" then
    local f = assert(T and FORCED[name] and forced(name) or loadfile(name))
    local b = string.dump(f, how[1] == "ds")
    assert(collectgarbage("isrunning"))
    f = assert(load(b))
    res = f()
  elseif how[1] == "o" then
    res = dofile(name)
  elseif how[1] == "gc" then
    local f = assert(loadfile(name)); f()
  elseif how[1] == "big" then
    if not _soft then
      local f = coroutine.wrap(assert(loadfile(name)))
      assert(f() == 'b')
      assert(f() == 'a')
    end
  end
  if how.ret == "deep" then assert(res == deep and deep); deep = nil
  elseif how.ret then assert(res == how.ret, name .. " returned " .. tostring(res))
  end
  collectgarbage()
  print(string.format("[suite] %s ok (%.2fs cpu)", name, os.clock() - c0))
end

if #msgs > 0 then warn("#tests not performed:\n  ", table.concat(msgs, "\n  "), "\n") end
assert(debug == nil, "a test file defined global 'debug'")
assert(Cstack == Cstacklevel(),
  "should be at the same C-stack level it was when started the tests")
print("final OK !!!")
