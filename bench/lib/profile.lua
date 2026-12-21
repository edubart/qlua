-- Helper for bench/profile.sh (run with bench/.build/lua-stock).
--
--   profile.lua attr SRCDIR WORKDIR      -> WORKDIR/attr.tsv (category, samples)
-- (WORKDIR/bin: absolute path of the profiled lua binary)
--   profile.lua report OUT.tsv OUT.md REF.tsv|- WORKDIR...
--
-- attr: WORKDIR holds 'script.txt' (perf script -F ip,sym,dso
-- --show-mmap-events of one run with LUA_JIT_DUMP=WORKDIR/dump), the dump
-- (tier-1 '<n>.txt' item lists, 'regions.txt' for tier-2/recursion code),
-- 'stats.txt' (stderr of a LUA_JIT_STATS=1 run) and 'name' (suite/bench).
-- Every sample is put in one category (CATS). Symbols of the lua binary are
-- mapped to their source file by scanning SRCDIR/*.c for definitions.
-- libc has no symbol table here: its samples are 'alloc' when they fall in
-- the address range of the exported malloc family (malloc.c is one block of
-- .text), else 'libc'.

local CATS = {
  { "interp", "interpreter loop (luaV_execute: code never compiled, and exits)" },
  { "t1.call", "tier-1 code: calls/returns (CALL, RETURN*, TAILCALL, VARARG*)" },
  { "t1.table", "tier-1 code: table access (GET*/SET*, SELF, NEWTABLE, SETLIST, LEN)" },
  { "t1.arith", "tier-1 code: arithmetic, compare, tests, jumps and loops" },
  { "t1.move", "tier-1 code: moves, loads, upvalues" },
  { "t1.other", "tier-1 code: other (CLOSURE, CONCAT, CLOSE, probes, ...)" },
  { "t2", "tier-2 region code" },
  { "rec", "recursion-tier code" },
  { "jit.other", "JIT code that is in no dump (freed or unknown)" },
  { "helpers", "JIT slow-path helpers (luaJ_h_*) and entry/exit/intrinsics" },
  { "compiler", "the JIT compiler itself" },
  { "gc", "garbage collector (lgc.c)" },
  { "alloc", "memory allocation (lmem.c, l_alloc, libc malloc family)" },
  { "table", "table implementation (ltable.c)" },
  { "string", "string creation and interning (lstring.c)" },
  { "strlib", "string library and pattern matching (lstrlib.c)" },
  { "ccall", "C calls and C API (ldo.c, lapi.c, lauxlib.c but l_alloc)" },
  { "libs", "other libraries (lbaselib, ltablib, lmathlib, ..., libm)" },
  { "libc", "libc outside malloc (memcpy, strtod, printf, ...)" },
  { "other", "everything else (rest of lvm.c, ltm.c, lobject.c, ld.so, ...)" },
}
local CATIDX = {}
for i, c in ipairs(CATS) do CATIDX[c[1]] = i end

local function die(msg)
  io.stderr:write("profile.lua: ", msg, "\n")
  os.exit(1)
end

local function readfile(p)
  local f = io.open(p, "r")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- tier-1 family of an opcode name
local FAMILY = {}
for op in ([[CALL TAILCALL RETURN RETURN0 RETURN1 VARARGPREP VARARG GETVARG]]):gmatch("%S+") do
  FAMILY[op] = "t1.call"
end
for op in ([[GETTABLE GETI GETFIELD SETTABLE SETI SETFIELD GETTABUP SETTABUP NEWTABLE
  SETLIST SELF LEN]]):gmatch("%S+") do FAMILY[op] = "t1.table" end
for op in ([[ADD ADDI ADDK SUB SUBK MUL MULK MOD MODK POW POWK DIV DIVK IDIV IDIVK
  BAND BANDK BOR BORK BXOR BXORK SHL SHR SHLI SHRI UNM BNOT NOT MMBIN MMBINI MMBINK
  EQ LT LE EQK EQI LTI LEI GTI GEI TEST TESTSET JMP FORPREP FORLOOP TFORPREP
  TFORCALL TFORLOOP]]):gmatch("%S+") do FAMILY[op] = "t1.arith" end
for op in ([[MOVE LOADI LOADF LOADK LOADKX LOADFALSE LFALSESKIP LOADTRUE LOADNIL
  GETUPVAL SETUPVAL]]):gmatch("%S+") do FAMILY[op] = "t1.move" end

-- source file -> category for symbols of the lua binary
local FILECAT = {
  ["lgc.c"] = "gc", ["lmem.c"] = "alloc", ["ltable.c"] = "table",
  ["lstring.c"] = "string", ["lstrlib.c"] = "strlib", ["ldo.c"] = "ccall",
  ["lapi.c"] = "ccall", ["lauxlib.c"] = "ccall",
  ["lbaselib.c"] = "libs", ["ltablib.c"] = "libs", ["lmathlib.c"] = "libs",
  ["liolib.c"] = "libs", ["loslib.c"] = "libs", ["lutf8lib.c"] = "libs",
  ["lcorolib.c"] = "libs", ["ldblib.c"] = "libs", ["loadlib.c"] = "libs",
}
local RUNTIME = { luaJ_run = true, luaJ_interp = true, luaJ_backedge = true,
  luaJ_hotentry = true, luaJ_pcaddr = true, luaJ_t2_unprobe = true }

-- symbol name -> source file, from definitions at column 0 in SRCDIR/*.c
local function symfiles(srcdir)
  local map = {}
  local p = io.popen("ls '" .. srcdir .. "'/*.c")
  for path in p:lines() do
    local file = path:match("([^/]+)$")
    local src = readfile(path) or ""
    for line in src:gmatch("[^\n]+") do
      if line:match("^[%a_]") and not line:match(";%s*$") and not line:match("^#") then
        -- the identifier right before the first '(' of a definition line
        local name = line:match("^[^(]-([%a_][%w_]*)%s*%(")
        if name and not line:match("^typedef") then map[name] = map[name] or file end
      end
    end
  end
  p:close()
  return map
end

local function symcat(sym, files)
  local base = sym:gsub("%.[%w_.]+$", "") -- .isra.0, .part.0, .constprop.0, .cold
  base = base:gsub("@plt$", "")
  if base == "luaV_execute" then return "interp" end
  if base:match("^luaJ_h_") or RUNTIME[base] or base:match("^luaJ_math_") or
      base:match("^luaJ_str_") then return "helpers" end
  if base == "l_alloc" then return "alloc" end
  local file = files[base]
  if file then
    if file:match("^ljit") then
      if base:match("exit") or base:match("deopt") or base:match("enter") or
          base:match("materiali") then return "helpers" end
      return "compiler"
    end
    if FILECAT[file] then return FILECAT[file] end
    return "other"
  end
  if base:match("^luaH_") then return "table" end
  if base:match("^luaC_") then return "gc" end
  if base:match("^luaS_") then return "string" end
  if base:match("^luaM_") then return "alloc" end
  if base:match("^luaD_") or base:match("^lua_") or base:match("^luaL_") then return "ccall" end
  if base:match("^luaJ_") then return "compiler" end
  return "other"
end

-- address ranges of JIT code: { lo, hi, cat }, sorted
local function jitranges(dump)
  local items = {}
  local p = io.popen("ls '" .. dump .. "' 2>/dev/null")
  for fn in p:lines() do
    if fn:match("^%d+%.txt$") then
      local f = io.open(dump .. "/" .. fn)
      local hdr = f:read("l") or ""
      local base = tonumber(hdr:match(" code 0x(%x+)") or "", 16)
      if base then
        for l in f:lines() do
          local off, size, coff, csize, op = l:match(
            "^%s*(%x+)%s+(%d+) cold%s+(%x+)%s+(%d+)%s+pc%s+%-?%d+%s+(%S+)")
          if off then
            local cat = FAMILY[op] or "t1.other"
            off, coff = tonumber(off, 16), tonumber(coff, 16)
            items[#items + 1] = { base + off, base + off + tonumber(size), cat }
            if tonumber(csize) > 0 then
              items[#items + 1] = { base + coff, base + coff + tonumber(csize), cat }
            end
          end
        end
      end
      f:close()
    end
  end
  p:close()
  local rf = io.open(dump .. "/regions.txt")
  if rf then
    for l in rf:lines() do
      local kind, addr, size = l:match("^(%S+) 0x(%x+) (%d+)")
      if kind then
        local a = tonumber(addr, 16)
        items[#items + 1] = { a, a + tonumber(size), kind == "rec" and "rec" or "t2" }
      end
    end
    rf:close()
  end
  -- later entries win on overlap (code freed and reused): sort by start,
  -- stable on input order
  for i, it in ipairs(items) do it[4] = i end
  table.sort(items, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a[4] < b[4]
  end)
  return items
end

local function findrange(items, ip)
  local lo, hi, best = 1, #items, nil
  while lo <= hi do -- last item with start <= ip
    local m = (lo + hi) // 2
    if items[m][1] <= ip then best = m; lo = m + 1 else hi = m - 1 end
  end
  -- scan back a little for an enclosing range (ranges do not nest much)
  for i = best or 0, math.max(1, (best or 0) - 8), -1 do
    local it = items[i]
    if ip >= it[1] and ip < it[2] then return it[3] end
  end
  return nil
end

-- libc: [lo, hi) of the malloc family (file offsets) from nm -D
local function libcmalloc(path)
  local lo, hi = math.huge, 0
  local p = io.popen("nm -D --defined-only '" .. path .. "' 2>/dev/null")
  for l in p:lines() do
    local a, name = l:match("^(%x+) [TtWwi] ([%w_]+)")
    if a and (name == "malloc" or name == "free" or name == "realloc" or name == "calloc" or
          name == "__libc_malloc" or name == "__libc_free" or name == "__libc_realloc" or
          name == "malloc_usable_size" or name == "memalign" or name == "posix_memalign" or
          name == "aligned_alloc" or name == "valloc" or name == "pvalloc" or name == "malloc_trim" or
          name == "mallinfo2" or name == "mallopt" or name == "malloc_stats" or name == "cfree") then
      a = tonumber(a, 16)
      if a < lo then lo = a end
      if a > hi then hi = a end
    end
  end
  p:close()
  if hi == 0 then return nil end
  return lo - 0x6000, hi + 0x6000 -- static helpers (_int_malloc ...) lie around them
end

local function attr(srcdir, work)
  local files = symfiles(srcdir)
  local luabin = (readfile(work .. "/bin") or ""):gsub("%s+$", "")
  local items = jitranges(work .. "/dump")
  local counts, total = {}, 0
  local maps = {} -- dso path -> { start, pgoff }
  local mlo, mhi, libcpath
  for l in io.lines(work .. "/script.txt") do
    local start, len, pgoff, path = l:match("PERF_RECORD_MMAP2 .-%[0x(%x+)%(0x(%x+)%) @ 0x(%x+) .-%]: r%-xp (%S+)")
    if start then
      maps[#maps + 1] = { tonumber(start, 16), tonumber(start, 16) + tonumber(len, 16),
        tonumber(pgoff, 16), path }
      if path:match("/libc%.so") and not libcpath then
        libcpath = path
        mlo, mhi = libcmalloc(path)
      end
    else
      local ip, sym, dso = l:match("^%s*(%x+)%s+(.-)%s+%((.*)%)%s*$")
      if ip then
        total = total + 1
        local a = tonumber(ip, 16)
        local cat
        if dso == luabin then
          cat = sym ~= "[unknown]" and symcat(sym, files) or "other"
        elseif dso:match("perf%-%d+%.map") or dso == "[unknown]" or dso:match("^//anon") then
          cat = findrange(items, a) or "jit.other"
        elseif dso:match("/libc%.so") then
          cat = "libc"
          for _, m in ipairs(maps) do
            if a >= m[1] and a < m[2] and m[4] == dso then
              local off = a - m[1] + m[3]
              if mlo and off >= mlo and off < mhi then cat = "alloc" end
              break
            end
          end
        elseif dso:match("/libm%.so") then
          cat = "libs"
        else
          cat = "other"
        end
        counts[cat] = (counts[cat] or 0) + 1
      end
    end
  end
  local out = assert(io.open(work .. "/attr.tsv", "w"))
  out:write("total\t", total, "\n")
  for _, c in ipairs(CATS) do out:write(c[1], "\t", counts[c[1]] or 0, "\n") end
  out:close()
end

-- ---- report --------------------------------------------------------------

local function parsestats(path)
  local s = readfile(path) or ""
  local ops, rejects, t2line, recline = {}, {}, nil, nil
  for l in s:gmatch("[^\n]+") do
    local op, comp, nat, ex = l:match("^%[jit%] (%u[%w_]*)%s+(%d+)%s+(%d+)%s+(%d+)$")
    if op then ops[#ops + 1] = { op, tonumber(nat), tonumber(ex) } end
    local why = l:match("^%[jit%] tier2: reject loop at pc %d+ %(line (.-)$")
    if why then
      local line, reason = why:match("^(%d+)%): (.*)$")
      rejects[reason or why] = rejects[reason or why] or {}
      local r = rejects[reason or why]
      r[#r + 1] = line
    end
    if l:match("^%[jit%] tier2: candidates") then t2line = l:gsub("^%[jit%] tier2: ", "") end
    if l:match("^%[jit%] rec:") then recline = l:gsub("^%[jit%] rec: ", "") end
  end
  table.sort(ops, function(a, b) return a[2] > b[2] end)
  return ops, rejects, t2line, recline
end

local function report(outtsv, outmd, ref, works)
  -- how far behind LuaJIT each benchmark is: 1 - luajit/qlua-jit (0 if ahead)
  local behind, refnote = {}, nil
  if ref ~= "-" then
    local v = {}
    for l in io.lines(ref) do
      local su, b, e, x = l:match("^(%S+)\t(%S+)\t(%S+)\t(%S+)$")
      if su then v[su .. "/" .. b .. "\0" .. e] = tonumber(x) end
    end
    for key, x in pairs(v) do
      local k, e = key:match("^(.-)%z(.*)$")
      if e == "qlua-jit" then
        local lj = v[k .. "\0luajit"]
        if lj and x and x > 0 then behind[k] = math.max(0, 1 - lj / x) end
      end
    end
    refnote = true
  end

  local rows = {}
  for _, w in ipairs(works) do
    local name = (readfile(w .. "/name") or "?"):gsub("%s+$", "")
    local a = readfile(w .. "/attr.tsv")
    if not a then die("no attribution in " .. w) end
    local r = { name = name, suite = name:match("^(.-)/") or "?", n = {}, total = 0 }
    for k, x in a:gmatch("(%S+)\t(%d+)") do
      if k == "total" then r.total = tonumber(x) else r.n[k] = tonumber(x) end
    end
    r.ops, r.rejects, r.t2, r.rec = parsestats(w .. "/stats.txt")
    r.behind = behind[name]
    rows[#rows + 1] = r
  end

  local function pct(r, c) return r.total > 0 and 100 * (r.n[c] or 0) / r.total or 0 end
  local tsv = assert(io.open(outtsv, "w"))
  local hdr = { "suite", "bench", "samples", "behind_luajit" }
  for _, c in ipairs(CATS) do hdr[#hdr + 1] = c[1] end
  tsv:write(table.concat(hdr, "\t"), "\n")
  for _, r in ipairs(rows) do
    local f = { r.suite, r.name:match("/(.*)$") or r.name, r.total,
      r.behind and string.format("%.3f", r.behind) or "NA" }
    for _, c in ipairs(CATS) do f[#f + 1] = string.format("%.2f", pct(r, c[1])) end
    tsv:write(table.concat(f, "\t"), "\n")
  end
  tsv:close()

  local md = {}
  local function p(s) md[#md + 1] = s or "" end
  -- only categories with >= 0.5% somewhere
  local shown = {}
  for _, c in ipairs(CATS) do
    for _, r in ipairs(rows) do
      if pct(r, c[1]) >= 0.5 then shown[#shown + 1] = c[1]; break end
    end
  end
  p("## Cycle attribution (qlua-jit, % of user-mode cycles)")
  p("")
  p("| bench | behind LJ | " .. table.concat(shown, " | ") .. " |")
  p("|:---|---:|" .. string.rep("---:|", #shown))
  local suites, ssum = {}, {}
  for _, r in ipairs(rows) do
    local f = { r.name, r.behind and string.format("%.2f", r.behind) or "-" }
    for _, c in ipairs(shown) do
      local x = pct(r, c)
      f[#f + 1] = x >= 0.5 and string.format("%.0f", x) or "."
    end
    p("| " .. table.concat(f, " | ") .. " |")
    if not ssum[r.suite] then ssum[r.suite] = { n = 0 }; suites[#suites + 1] = r.suite end
    local s = ssum[r.suite]
    s.n = s.n + 1
    for _, c in ipairs(CATS) do s[c[1]] = (s[c[1]] or 0) + pct(r, c[1]) end
  end
  p("")
  p("Columns (categories under 0.5% everywhere are left out; '.' = under 0.5%):")
  p("")
  for _, c in ipairs(CATS) do p("- `" .. c[1] .. "`: " .. c[2]) end
  p("- `behind LJ` = 1 - luajit/qlua-jit from the reference results " ..
    "(the share of qlua-jit's time it would have to lose to tie LuaJIT; 0 = ahead).")
  p("")
  p("### Per suite (mean share over its benchmarks, %)")
  p("")
  p("| suite | n | " .. table.concat(shown, " | ") .. " |")
  p("|:---|---:|" .. string.rep("---:|", #shown))
  for _, su in ipairs(suites) do
    local s = ssum[su]
    local f = { su, tostring(s.n) }
    for _, c in ipairs(shown) do f[#f + 1] = string.format("%.1f", s[c] / s.n) end
    p("| " .. table.concat(f, " | ") .. " |")
  end
  p("")
  p("### Opportunity ranking")
  p("")
  if refnote then
    p("Score of a category = sum over benchmarks of (its share of the benchmark's cycles) x " ..
      "(behind LJ). Categories that cost time in many programs that are behind LuaJIT rank first. " ..
      "'programs' = benchmarks behind LuaJIT where the category has >= 5% of the cycles.")
    p("")
    local opp = {}
    for _, c in ipairs(CATS) do
      local sc, nprog, top = 0, 0, {}
      for _, r in ipairs(rows) do
        local sh = pct(r, c[1]) / 100
        if r.behind and r.behind > 0 then
          sc = sc + sh * r.behind
          if sh >= 0.05 then nprog = nprog + 1 end
          top[#top + 1] = { r.name, sh * r.behind }
        end
      end
      table.sort(top, function(a, b) return a[2] > b[2] end)
      local tl = {}
      for i = 1, math.min(3, #top) do
        if top[i][2] >= 0.005 then tl[#tl + 1] = string.format("%s %.2f", top[i][1], top[i][2]) end
      end
      opp[#opp + 1] = { c[1], sc, nprog, table.concat(tl, ", ") }
    end
    table.sort(opp, function(a, b) return a[2] > b[2] end)
    p("| rank | category | score | programs | top contributors |")
    p("|---:|:---|---:|---:|:---|")
    for i, o in ipairs(opp) do
      if o[2] >= 0.005 then
        p(string.format("| %d | %s | %.2f | %d | %s |", i, o[1], o[2], o[3], o[4]))
      end
    end
  else
    p("(no reference results: pass --ref LABEL to rank categories)")
  end
  p("")
  p("### Tier-1 hot opcodes and tier-2 regions (LUA_JIT_STATS=1 run)")
  p("")
  p("| bench | top 5 opcodes by tier-1 executions (M) | tier 2 | rejected loops (reason: lines) |")
  p("|:---|:---|:---|:---|")
  for _, r in ipairs(rows) do
    local tops = {}
    for i = 1, math.min(5, #r.ops) do
      local o = r.ops[i]
      if o[2] > 0 then
        tops[#tops + 1] = string.format("%s %.1f%s", o[1], o[2] / 1e6,
          o[3] > 0 and string.format(" (exits %.1f)", o[3] / 1e6) or "")
      end
    end
    local rej, reasons = {}, {}
    for why in pairs(r.rejects) do reasons[#reasons + 1] = why end
    table.sort(reasons)
    for _, why in ipairs(reasons) do
      local lines, seen = {}, {}
      for _, ln in ipairs(r.rejects[why]) do
        if not seen[ln] then seen[ln] = true; lines[#lines + 1] = ln end
      end
      rej[#rej + 1] = why .. ": " .. table.concat(lines, ",")
    end
    local t2 = r.t2 and r.t2:match("^(candidates %d+, compiled %d+, rejected %d+)") or "-"
    if r.t2 then
      local ent = r.t2:match("entries (%d+)")
      if ent then t2 = t2 .. ", entries " .. ent end
    end
    if r.rec then
      local sp, en = r.rec:match("specialized (%d+), entries (%d+)")
      if sp and tonumber(sp) > 0 then t2 = t2 .. "; rec " .. sp .. " fn, " .. en .. " entries" end
    end
    p(string.format("| %s | %s | %s | %s |", r.name, table.concat(tops, ", "), t2,
      #rej > 0 and table.concat(rej, "; ") or "-"))
  end
  local f = assert(io.open(outmd, "w"))
  f:write(table.concat(md, "\n"), "\n")
  f:close()
end

local cmd = arg[1]
if cmd == "attr" then
  attr(arg[2], arg[3])
elseif cmd == "report" then
  local works = {}
  for i = 5, #arg do works[#works + 1] = arg[i] end
  report(arg[2], arg[3], arg[4], works)
else
  die("usage: profile.lua attr SRCDIR WORKDIR | report OUT.tsv OUT.md REF|- WORKDIR...")
end
