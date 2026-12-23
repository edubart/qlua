-- Helper of bench/causes.sh (run with bench/.build/lua-stock).
--   causes.lua attr WORK BIN < 'perf script' text   adds up samples by place
-- WORK/dump: tier 1's '<pid>-<n>.txt' and tier 2's 'items.txt' of a build with
-- -DLUAJ_PROF (ljit_r_prof.h).  A sample in C code belongs to the piece of
-- compiled code that called it (the CPU's call stack).  Output, a line per
-- place: samples, tier (1; 2; x: an exit or edge of a region; -), function
-- (line), pc, line, opcode, stencil, note, C function called, C function it is in.

if arg[1] == "count" then  -- runs of each place: times, tier, function, pc, line, opcode, stencil, note
  local w, n, seq, items, out = arg[2], {}, nil, {}, {}
  local f = io.open(w .. "/counts.txt")
  if not f then return end  -- (no region)
  for l in f:lines() do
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

if arg[1] == "report" then  -- FILE.tsv ...: the causes, summed over the programs
  -- share: of the cycles, mean of the programs; bound: how much faster (geomean)
  -- they would be without it, 'part' of its cycles being the avoidable ones
  local function calls (r) return r.note:match("^L:%d+ ") end
  local math = {}
  for n in ("floor ceil sqrt abs min max exp log sin cos tan asin acos atan huge pi fmod random"):gmatch("%S+") do
    math["." .. n] = true end
  local rules = {  -- the first that holds: name, part, test
    {"compiling, failed checks", 1, function (r) return r.leaf == "compile" or r.cal:find("deopt") or r.cal:find("backedge") or r.leaf:find("t2enter") end},
    {"exits", 1, function (r) return r.tier == "x" end},
    {"libm, '^'", 0, function (r) return r.leaf == "libm" or r.cal:find("pow") or r.cal == "fatan" end},
    {"float %", .6, function (r) return (r.cal .. r.leaf):find("nummod") end},
    {"looking up math.f", 1, function (r) return r.reg and (r.note == "_ENV.math" or r.op == "GETFIELD" and math[r.note]) end},
    {"checks of calls of builtins", .5, function (r) return r.reg and (r.note:find("^math%.") or r.op == "TAILCALL" and r.tier == "2") end},
    {"fields of upvalue tables", .6, function (r) return r.reg and r.op == "GETTABUP" and not r.note:find("^_ENV") end},
    {"ipairs loops", .85, function (r) return r.op:find("^TFOR") and (r.cal == "" or r.cal == "luaH_getint") or (r.cal .. r.note):find("ipairs") end},
    {"other iterators", .5, function (r) return r.op == "TFORCALL" end},
    {"calls and returns of Lua functions", .8, function (r) return r.cal == "luaJ_h_return" or r.tier ~= "2" and r.op:find("^RETURN") or
       r.tier == "1" and r.op:find("CALL") or r.tier == "b" and calls(r) end},
    {"table.sort", .5, function (r) return r.cal:find("^luaD_pre") and (r.leaf .. " "):find("sort") or r.leaf:find("^lua_[gs]eti") end},
    {"allocation, collector", .5, function (r) return r.leaf:find("^lua[CM]_") or r.leaf:find("mark") or r.leaf:find("sweep") or r.leaf:find("free") or
       r.leaf:find("span") or r.cal:find("newtable") end},
    {"tables in C", .4, function (r) return r.cal:find("finishset") or r.cal:find("^luaH_") or r.cal:find("append") or r.cal:find("tabslow") end},
    {"calls of C functions", .7, function (r) return r.cal:find("libfast") or r.cal:find("slow") or r.cal:find("^luaD_") end},
    {"driver, interpreter", .7, function (r) return (r.cal .. r.leaf):find("luaV_execute") or r.cal:find("luaJ_run") or r.cal:find("enter_asm") or r.cal:find("hotentry") end},
    {"tier 1", .5, function (r) return r.tier == "1" end},
    {"bridges", .8, function (r) return r.tier == "b" end},
    {"region: checks", .6, function (r) return r.st:find("^t2_ld%a_") or r.st:find("^t2_chk") or r.st:find("^tr_upok") or r.st:find("room") or
       r.st:find("^tr_chk") or r.st:find("^tm_b[kl]") end},
    {"region: arrays", .3, function (r) return r.op:find("TABLE$") or r.op:find("^[GS]ETI$") end},
    {"region: fields, upvalues, loops", .3, function (r) return r.op:find("FIELD") or r.op:find("UPVAL") or r.op:find("^FOR") end},
    {"region: the rest", .1, function (r) return r.tier == "2" end},
    {"other", 0, function () return true end}}
  local share, cut, n = {}, {}, #arg - 1
  for p = 2, #arg do
    local rows, tot = {}, 0
    for l in io.lines(arg[p]) do
      local c, tier, op, st, note, cal, leaf =
        l:match("^(%d+)\t(%S+)\t%d+\t%d+\t%d+\t(%S+)\t(%S+)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
      if not (tier == "-" and (leaf:find("^lib") and leaf ~= "libm" or leaf == "ld" or (cal .. leaf):find("prof_"))) then
        rows[#rows + 1] = {n = tonumber(c), tier = tier, op = op, st = st, note = note, cal = cal,
                           leaf = leaf, reg = tier == "2" or tier == "b"}
        tot = tot + tonumber(c)
      end
    end
    for _, r in ipairs(rows) do
      for i, u in ipairs(rules) do
        if u[3](r) then
          share[i] = share[i] or {}; share[i][p] = (share[i][p] or 0) + r.n / tot
          break
        end
      end
    end
  end
  print("| cause | share, % | bound, % | programs over 2% | most in |\n|:---|---:|---:|---:|:---|")
  local out = {}
  for i, u in ipairs(rules) do
    local sum, log, many, top = 0, 0, 0, {}
    for p, x in pairs(share[i] or {}) do
      sum = sum + x; log = log + _G.math.log(1 - _G.math.min(.97, u[2] * x))
      if u[2] * x >= .02 then many = many + 1 end
      top[#top + 1] = {x, arg[p]:match("([^/]+)%.tsv$")}
    end
    table.sort(top, function (a, b) return a[1] > b[1] end)
    for k = 1, #top do top[k] = k <= 4 and ("%s %.0f"):format(top[k][2], 100 * top[k][1]) or nil end
    out[i] = {1 - _G.math.exp(log / n), ("| %s | %.1f | %.1f | %d | %s |"):format(u[1], 100 * sum / n,
              100 * (1 - _G.math.exp(log / n)), many, table.concat(top, ", "))}
  end
  table.sort(out, function (a, b) return a[1] > b[1] end)
  for _, o in ipairs(out) do print(o[2]) end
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
      local place, callee, leaf, cfn = find(ranges, ip), "", ""
      if not place then
        leaf = sym(ip); callee = leaf
        for from, to in stack:gmatch("0x(%x+)/0x(%x+)/") do
          place = find(ranges, tonumber(from, 16))
          local s = sym(tonumber(to, 16))
          if place then callee = s; break end
          if s:match("^luaV_exec") or s:match("^luaJ_run") or s:match("^luaJ_enter") or
             s:match("^ccall") or s:match("^luaD_call") or find(ranges, tonumber(to, 16)) then break end
          if s:match("^luaD_pre") or s:match("^luaJ_libfast") then cfn = cfn or callee end
          callee = s  -- (called by a jump from compiled code: the outermost one)
        end
        if cfn and cfn ~= callee then callee = callee .. ":" .. cfn end  -- (the library function)
      end
      local k = (place or "-\t0\t0\t0\t-\t-\t") .. "\t" .. callee .. "\t" .. leaf
      count[k] = (count[k] or 0) + 1
    end
  end
end
for k, n in pairs(count) do print(n .. "\t" .. k) end
