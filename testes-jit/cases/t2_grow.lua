-- tier 2, t2grow: which table deopts count towards giving a region up.
-- A store of the key asize+1, absent from the hash part, into a table
-- with no __newindex grows the table: not counted (the region stays).
-- Anything else counts as before: a key already in the hash part, a
-- __newindex metatable (also one added in the middle of the loop), a key
-- past asize+1 (holes).  Results are printed (identical in every engine);
-- then a child process run with LUA_JIT_LOOPS reports which regions were
-- given up (a binary without the JIT writes no census: 'ok' as well).
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end

local child = [==[
local function grow(n)        -- fresh tables, appends: growth deopts
  local t = {}
  for i = 1, n do t[i] = i * 2 end
  return t
end
local function inhash(t)      -- key asize+1 already in the hash part
  for i = 1, 3 do t[1] = i end
  return t[1]
end
local function newindex(n)    -- key asize+1, absent, but __newindex
  local log = 0
  local t = setmetatable({}, {__newindex = function(t, k, v) log = log + v end})
  for i = 1, n do t[1] = i end
  return log
end
local function holes(n)       -- keys past asize+1: counted
  local t = {}
  for i = 1, n do t[3 * i] = i end
  return t[3 * n]
end
local s = 0
for r = 1, 300 do
  s = s + #grow(100) + inhash({[1] = 0}) + newindex(40) + holes(40)
end
print(s)
]==]

-- the same loops, results printed (differential part)
local f = assert(load(child))
local function shared(n, addmt)   -- a metatable added in the middle of the loop
  local t, log = {}, {}
  for i = 1, n do
    t[i] = i + 0.5
    if i == addmt then
      setmetatable(t, {__newindex = function(t, k, v) log[#log + 1] = k; rawset(t, k, v * 2) end})
    end
  end
  return #log, t[n], t[addmt + 1], math.type(t[n])
end
for r = 1, 3 do P(shared(50, 20), shared(10, 1), shared(70, 64)) end
local function holes2(n, step)    -- holes, then into the hash part
  local t = {1, 2, 3}
  for i = 1, n do t[3 + step * i] = i end
  local c = 0
  for k = 1, 3 + step * n do if t[k] then c = c + 1 end end
  return c, t[3 + step * n]
end
for r = 1, 3 do P(holes2(30, 1), holes2(30, 2), holes2(5, 7)) end

local tmp = os.tmpname()
local fh = io.open(tmp, "w"); fh:write(child); fh:close()
local loops = tmp .. ".loops"
local lua = arg and arg[-1] or "lua"
local p = io.popen("LUA_JIT_LOOPS=" .. loops .. " " .. lua .. " " .. tmp .. " 2>/dev/null")
P("child", p:read("a"):gsub("%s+$", ""))
p:close()
-- census: C <id> <source> <line> ...; T <id> <head> <end> <state> ...
local state, src = {}, {}
local lf = io.open(loops)
if lf then
  for l in lf:lines() do
    local id, s, line = l:match("^C (%d+) (%S+) (%d+)")
    if id and s:sub(1, 1) == "@" then src[id] = tonumber(line) end
    local tid, st = l:match("^T (%d+) %d+ %d+ (%d+)")
    if tid and src[tid] then state[src[tid]] = tonumber(st) end
  end
  lf:close()
end
os.remove(tmp); os.remove(loops)
-- expected states (by line of definition): 1 compiled, 2 given up
local want = {[1] = 1, [6] = 2, [10] = 2, [16] = 2}
local ok = true
if next(state) then
  for line, w in pairs(want) do
    if state[line] ~= w then ok = false; P("state of loop in function at line", line, state[line], "want", w) end
  end
end
P("census", ok and "ok" or "BAD")
print(table.concat(out, "\n"))
