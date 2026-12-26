--[[
** testes-jit/stencilrefs.lua: list the stencils no emitter can select.
**
** usage: lua testes-jit/stencilrefs.lua [SRCDIR]   (default: .)
**
** A stencil in SRCDIR/ljit_stencils.h (run after a build) is reachable
** when its name is an opcode name (the default 'jit_st_<OPNAME>',
** lopnames.h), when some JIT source (ljit.c, ljit_r_*.c, ljit_v*.c, macro-expanded
** by 'gcc -E') names its enum constant 'JIT_ST_<name>', or when it
** matches a string "tm_...", "t2_..." or "tr_..." of the region compiler:
** a format ('%d' = digits, '%s' = word characters, possibly none, '%c' =
** one letter), maybe followed by one of the strings "%s_...".
** Prints every other stencil and exits 1 if there is any.
** Both rules over-approximate (a constant may be named on a path that
** is never taken; a format digit may be a register that is never
** allocated): a name it reports is certainly never selected.
--]]

local dir = arg[1] or "."

local function slurp (name)
  local f = assert(io.open(dir .. "/" .. name, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

-- generated stencil names
local gen = slurp("ljit_stencils.h")
local names = {}
for n in gen:gmatch("\n  JIT_ST_([%w_]+),") do names[#names + 1] = n end
assert(#names > 0, "no stencil enum in ljit_stencils.h")

-- opcode names (default stencils)
local reach = {}
for n in slurp("lopnames.h"):gmatch('"([%u%d]+)"') do reach[n] = true end

-- sources of the emitters, macro-expanded ('gcc -E'; selectors build
-- names by token pasting), without the lines of ljit_stencils.h itself
local srcs = { "ljit.c", "ljit_v.c" }  -- (ljit_v.c includes ljit_v_*.c)
local p = io.popen("ls " .. dir .. "/ljit_r_*.c")
for l in p:lines() do srcs[#srcs + 1] = l:match("[^/]+$") end
p:close()

-- (letters of 'stencilnamed', and those of 'vtemplate', which ljit_v_ops.h lists; a register may
-- follow those, and in a format for 'sprintf' their '%' is twice there)
local part = { d = "%d+", s = "[%w_]*", c = "%w",
  a = "%d", b = "%d", r = "%d", B = "[%dk]", C = "[%dk]", D = "[%dk]", t = "[fi]", e = "e?" }
local function topat (fmt)
  return (fmt:gsub("%%%%?(%a)(%d?)", function (c, reg)
    return part[c] .. (c:find("[a-dB-D]") and "" or reg)
  end))
end

local pats, ends = {}, {}
for _, f in ipairs(srcs) do
  local cmd = string.format("cd '%s' && gcc -E -DLUA_USE_JIT -DLUA_USE_LINUX %s",
                            dir, f)
  local pp = assert(io.popen(cmd))
  local s = pp:read("a")
  assert(pp:close(), "gcc -E failed on " .. f)
  local keep, cur = {}, f
  for l in s:gmatch("[^\n]*") do
    local file = l:match('^# %d+ "([^"]*)"')
    if file then cur = file
    elseif not cur:match("ljit_stencils%.h$") then keep[#keep + 1] = l end
  end
  s = table.concat(keep, "\n")
  for n in s:gmatch("JIT_ST_([%w_]+)") do reach[n] = true end
  for fmt in s:gmatch('"(t[2mr]_[^"]*)"') do
    local pat = topat(fmt)
    pats[#pats + 1] = pat
  end
  for fmt in s:gmatch('"%%s(_[%w_%%]*)"') do ends[#ends + 1] = topat(fmt) end
end
for i = 1, #pats do
  for _, e in ipairs(ends) do pats[#pats + 1] = pats[i] .. e end
end

-- (test builds only: ljit_v_test.c)
reach.tr_force, reach.tr_hook, reach.tr_exit = true, true, true

local dead = {}
for _, n in ipairs(names) do
  local ok = reach[n]
  for _, pat in ipairs(pats) do
    if ok then break end
    ok = n:match("^" .. pat .. "$") ~= nil
  end
  if not ok then dead[#dead + 1] = n end
end

print(string.format("stencils: %d generated, %d never selected", #names, #dead))
for _, n in ipairs(dead) do print("  " .. n) end
os.exit(#dead == 0 and 0 or 1)
