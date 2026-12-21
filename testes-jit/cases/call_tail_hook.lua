-- Hooks turned on where compiled code returns into its caller without a
-- poll: a tail-called C function (debug.sethook, luaJ_h_tailslow; plain
-- and vararg) and a __close run by a compiled RETURN (k set).  The
-- caller must go on in the interpreter, which runs its line hooks.
-- Run by stockdiff.sh (and diff.sh)
local log = {}
local function h (ev, line) log[#log + 1] = ev:sub(1, 1) .. line end
local function seth () return debug.sethook(h, "l") end  -- TAILCALL to C
local function sethv (...) return debug.sethook(...) end  -- vararg TAILCALL
local function tail (i)
  local a = i
  seth()
  a = a + 1
  a = a + 2
  debug.sethook()
  sethv(h, "l")
  a = a + 3
  debug.sethook()
  return a
end
local function f (x)
  local c <close> = setmetatable({}, {__close = function ()
    debug.sethook(h, "l") end})
  return x, x + 1        -- RETURN with k: the hook is set by __close
end
local function close (i)
  local a, b = f(i)
  a = a + 1
  b = b + 2
  debug.sethook()
  return a + b
end
for i = 1, 60 do
  local r1 = tail(i)
  local l1 = table.concat(log, " "); log = {}
  local r2 = close(i)
  local l2 = table.concat(log, " "); log = {}
  if i == 1 or i % 20 == 0 then print(i, r1, l1, r2, l2) end
end
