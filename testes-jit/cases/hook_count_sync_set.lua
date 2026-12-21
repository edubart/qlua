-- Count hooks (period 7 and 1) set synchronously in the middle of
-- compiled code: from a Lua callee, from a metamethod (__index), from a
-- C function called directly (debug.sethook) and through pcall, in
-- numeric loops, in vararg functions around SETLIST (C == 0 and the
-- EXTRAARG form) and before VARARGPREP of a callee.  Every event logs
-- the line and the function of the instruction it counts: the counted
-- instructions and the hookcount state must be stock's after every
-- exit and re-entry (LUA_JIT_STRESS=exit included).
-- Run by stockdiff.sh (and diff.sh)
local log = {}
local function h (ev)
  local d = debug.getinfo(2, "lS")
  log[#log + 1] = d.linedefined .. ":" .. d.currentline
end
local N
local function on () debug.sethook(h, "", N) end
local function off () debug.sethook() end
local mt = {__index = function (t, k) on(); return k end}
local floor = math.floor
local ARGS = {}
for i = 1, 300 do ARGS[i] = i end

local function callee_loop (...)      -- set by a Lua callee, vararg
  local t = {...}
  local x = 0
  on()
  for i = 1, 10 do x = x + floor(i * 0.5) end
  off()
  return x, #t
end
local function meta_loop (...)        -- set by __index
  local p = setmetatable({}, mt)
  local x = 0
  for i = 1, 10 do
    if i == 3 then x = x + #p.key end
    x = x + i // 1
  end
  off()
  return x
end
local function cfunc_setlist (...)    -- set by a C function, then SETLIST
  debug.sethook(h, "", N)
  local t = {...}
  local u = {1, 2, 3, ...}
  off()
  return #t + #u
end
local function pcall_loop (n)         -- set through pcall inside a loop
  local s = 0
  for i = 1, n do
    if i == 4 then pcall(debug.sethook, h, "", N) end
    s = s + i
  end
  off()
  return s
end
local function vcallee (...) local t = {...}; return #t end
local function before_vararg (...)    -- set right before a vararg call
  on()
  local r = vcallee(...)
  r = r + vcallee(1, 2)
  off()
  return r
end
local function big_setlist (...)      -- SETLIST with EXTRAARG (k)
  local a1, a2, a3, a4, a5 = 1, 2, 3, 4, 5
  on()
  local t = {a1, a2, a3, a4, a5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
    18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35,
    36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53,
    54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, ...}
  off()
  return #t
end

local tests = {
  {"callee_loop", callee_loop, 1, 2, 3},
  {"meta_loop", meta_loop},
  {"cfunc_setlist", cfunc_setlist, 1, 2, 3, 4},
  {"pcall_loop", pcall_loop, 12},
  {"before_vararg", before_vararg, 1, 2, 3},
  {"big_setlist", big_setlist, table.unpack(ARGS)},
}
for it = 1, 60 do
  for _, t in ipairs(tests) do
    for _, n in ipairs{7, 1} do
      N, log = n, {}
      local r = t[2](table.unpack(t, 3))
      if it == 1 or it % 20 == 0 then
        print(it, t[1], n, r, #log, table.concat(log, " "))
      end
    end
  end
end
