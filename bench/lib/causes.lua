-- Helper of bench/causes.sh (run with bench/.build/lua-stock).
--   causes.lua attr WORK BIN < 'perf script' text   adds up samples by place
-- WORK/dump: tier 1's '<pid>-<n>.txt' and tier 2's 'items.txt' of a build with
-- -DLUAJ_PROF (ljit_r_prof.h).  A sample in C code belongs to the piece of
-- compiled code that called it (the CPU's call stack).  Output, a line per
-- place: samples, tier (1; 2; x: an exit or edge of a region; -), function
-- (line), pc, line, opcode, stencil, note, C function called, C function it is in.

if arg[1] == "count" then  -- runs of each place: times, tier, function, pc, line, opcode, stencil, note
  local w, n, seq, items, out = arg[2], {}, nil, {}, {}
  for l in io.lines(w .. "/counts.txt") do
    local r, i, c = l:match("(%d+)\t(%d+)\t(%d+)")
    n[r .. ":" .. i] = tonumber(c)
  end
  local def, k, exits = 0, 0, {}
  local function flush ()
    for i, t in ipairs(items) do
      local c = n[seq .. ":" .. i - 1]
      if c and t[11] == "t2_count" then
        local j, br, nx = i + 1, nil, items[i + 1] or t
        while items[j] and items[j][11] ~= "t2_count" do
          if items[j][7] == t[7] and not items[j][11]:match("^t[mr2]_") then br = items[j][11] end
          j = j + 1
        end
        local e = exits[i - 1]
        local r = table.concat({e and "x" or br and "b" or "2", def, t[7], e and e[5] or t[8],
          e and e[7] or t[10], e and "kind" .. e[3] .. "." .. e[4] or br or nx[11], t[12] or ""}, "\t")
        out[r] = (out[r] or 0) + c
      end
    end
  end
  for l in io.lines(w .. "/items.txt") do
    local t = {}
    for x in (l .. "\t"):gmatch("([^\t]*)\t") do t[#t + 1] = x end
    if t[1] == "R" then
      if seq then flush() end
      seq = t[2]; def = t[5]; items = {}; exits = {}
    elseif t[1] == "I" then items[#items + 1] = t
    elseif t[1] == "E" then exits[tonumber(t[2])] = t end
  end
  if seq then flush() end
  for r, c in pairs(out) do print(c .. "\t" .. r) end
  return
end

local work, bin = arg[2], arg[3]
local ranges, regs = {}, {}
local function add (lo, n, r) if n > 0 then ranges[#ranges + 1] = {lo, lo + n, r, #ranges} end end

for fn in io.popen("ls " .. work .. "/dump"):lines() do
  if fn:match("^%d+%-%d+%.txt$") then
    local def, base
    for l in io.lines(work .. "/dump/" .. fn) do
      if not base then
        def, base = l:match(":(%d+) code 0x(%x+)"); base = base and tonumber(base, 16)
      else
        local off, size, coff, csize, pc, op, st, line, key =
          l:match("^%s*(%x+)%s+(%d+) cold%s+(%x+)%s+(%d+)%s+pc%s+(%-?%d+)%s+(%S+)%s+(%S+) (%d+) (%S+)$")
        if off then
          local r = table.concat({"1", def, pc, line, op, st, key}, "\t")
          add(base + tonumber(off, 16), tonumber(size), r)
          add(base + tonumber(coff, 16), tonumber(csize), r)
        end
      end
    end
  end
end
local f = io.open(work .. "/dump/items.txt")
if f then
  local base, def, items
  local function flush ()  -- a pc with an ordinary stencil is a bridge
    if not items then return end
    local br = {}
    for _, i in ipairs(items) do
      if i[5] == "0" and not i[10]:match("^t[mr2]_") then br[i[6]] = i[10] end
    end
    for _, i in ipairs(items) do
      local b = i[5] == "0" and br[i[6]]
      local r = table.concat({i[5] == "0" and (b and "b" or "2") or "x", def, i[6], i[7], i[9],
                              b or i[10], i[11]}, "\t")
      add(base + tonumber(i[1], 16), tonumber(i[2]), r)
      add(base + tonumber(i[3], 16), tonumber(i[4]), r)
    end
  end
  for l in f:lines() do
    local t = {}
    for x in (l .. "\t"):gmatch("([^\t]*)\t") do t[#t + 1] = x end
    if t[1] == "R" then flush(); base = tonumber(t[3], 16); def = t[5]; items = {}
    elseif t[1] == "I" then table.remove(t, 1); items[#items + 1] = t end
  end
  flush()
end
table.sort(ranges, function (a, b) return a[1] < b[1] or a[1] == b[1] and a[4] < b[4] end)

local function find (t, a)
  local lo, hi = 1, #t
  while lo < hi do
    local m = (lo + hi + 1) // 2
    if t[m][1] <= a then lo = m else hi = m - 1 end
  end
  local r = t[lo]
  return r and a >= r[1] and a < r[2] and r[3] or nil
end

local syms, maps = {}, {}
for l in io.popen("nm -n " .. bin):lines() do
  local a, n = l:match("^(%x+) [tTwW] (%S+)")
  if a then syms[#syms + 1] = {tonumber(a, 16), 0, (n:gsub("%..*", ""))} end
end
for i, s in ipairs(syms) do s[2] = syms[i + 1] and syms[i + 1][1] or s[1] + 4096 end
local function sym (a)
  for _, m in ipairs(maps) do
    if a >= m[1] and a < m[2] then
      if m[4] == bin then return find(syms, a - m[1] + m[3]) or "?" end
      return m[4]:match("([^/]+)$"):gsub("[.%-].*", "")
    end
  end
  return "?"
end

local count = {}
for l in io.lines() do
  local s, n, off, path = l:match("PERF_RECORD_MMAP2 .-%[0x(%x+)%(0x(%x+)%) @ (%w+) .-%]: r%-xp (%S+)")
  if s then
    s = tonumber(s, 16); maps[#maps + 1] = {s, s + tonumber(n, 16), tonumber(off), path}
  else
    local ip, stack = l:match("^%s*(%x+)(.*)$")
    if ip then
      ip = tonumber(ip, 16)
      local place, callee, leaf = find(ranges, ip), "", ""
      if not place then
        leaf = sym(ip); callee = leaf
        for from, to in stack:gmatch("0x(%x+)/0x(%x+)/") do
          place = find(ranges, tonumber(from, 16))
          local s = sym(tonumber(to, 16))
          if place then callee = s; break end
          if s:match("^luaV_exec") or s:match("^luaJ_run") or s:match("^luaJ_enter") or
             s:match("^ccall") or s:match("^luaD_call") or find(ranges, tonumber(to, 16)) then break end
          callee = s  -- (called by a jump from compiled code: the outermost one)
        end
      end
      local k = (place or "-\t0\t0\t0\t-\t-\t") .. "\t" .. callee .. "\t" .. leaf
      count[k] = (count[k] or 0) + 1
    end
  end
end
for k, n in pairs(count) do print(n .. "\t" .. k) end
