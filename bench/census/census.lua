-- Loop and function census: joins per-pc execution counts from an
-- instrumented interpreter (<prog>.pcc, see bench/census.sh) with the JIT's
-- static tier-2 status and tier-1 counts (<prog>.jl, LUA_JIT_LOOPS=<file>).
-- usage: lua bench/census/census.lua <dir> prog1 prog2 ...   (markdown on stdout)

local dir = assert(arg[1], "usage: census.lua <dir> prog...")
local progs = {}
for i = 2, #arg do progs[#progs + 1] = arg[i] end

local function pct(x, tot) return tot > 0 and 100 * x / tot or 0 end
local function f1(x) return string.format("%.1f", x) end

-- opcode classes
local CLS = {}
local function cls(c, list) for op in list:gmatch("%S+") do CLS[op] = c end end
cls("arith", "ADD SUB MUL DIV MOD IDIV POW ADDK SUBK MULK DIVK MODK POWK IDIVK ADDI BAND BOR BXOR BANDK BORK BXORK SHL SHR SHLI SHRI UNM BNOT MMBIN MMBINI MMBINK")
cls("cmp", "EQ LT LE EQK EQI LTI LEI GTI GEI TEST NOT")
cls("move", "MOVE LOADI LOADF LOADK LOADKX LOADFALSE LFALSESKIP LOADTRUE LOADNIL")
cls("ctl", "JMP FORLOOP FORPREP")
cls("field", "GETFIELD SETFIELD SELF")
cls("global", "GETTABUP SETTABUP")
cls("upv", "GETUPVAL SETUPVAL")
cls("array", "GETTABLE GETI SETTABLE SETI")
cls("call", "CALL TAILCALL TFORCALL TFORPREP TFORLOOP")
cls("ret", "RETURN RETURN0 RETURN1")
cls("alloc", "NEWTABLE CLOSURE CONCAT SETLIST")
local MIX = {"arith", "cmp", "move", "ctl", "field", "global", "upv", "array",
             "call", "ret", "alloc", "other"}

-- tier-2 'supported' (ljit_r_t2.c) plus CLOSE
local SUP = {}
for op in ([[MOVE LOADI LOADF LOADK ADD SUB MUL DIV MOD IDIV ADDK SUBK MULK
  DIVK MODK IDIVK ADDI BAND BOR BXOR BANDK BORK BXORK UNM SHL SHR SHLI SHRI
  MMBIN MMBINI MMBINK LT LE EQ LTI LEI GTI GEI EQI EQK TEST JMP GETTABLE GETI
  SETTABLE SETI GETUPVAL CLOSE]]):gmatch("%S+") do SUP[op] = true end

-- blocking class of an unsupported opcode in a loop body
local function blockclass(op)
  if op == "GETFIELD" or op == "SETFIELD" then return "field"
  elseif op == "SELF" then return "self"
  elseif op == "CALL" or op == "TAILCALL" then return "call"
  elseif op == "TFORCALL" or op == "TFORPREP" or op == "TFORLOOP" then return "gfor"
  elseif op == "SETUPVAL" then return "upvalw"
  elseif op == "GETTABUP" or op == "SETTABUP" then return "global"
  elseif op == "NEWTABLE" or op == "CLOSURE" or op == "CONCAT" or op == "SETLIST" or op == "EXTRAARG" then return "alloc"
  elseif op == "FORPREP" or op == "FORLOOP" then return "inner"
  elseif op == "LEN" then return "other:len"
  elseif op == "LOADTRUE" or op == "LOADFALSE" or op == "LFALSESKIP" or op == "NOT" or op == "TESTSET" then return "other:bool"
  elseif op == "RETURN" or op == "RETURN0" or op == "RETURN1" then return "other:return"
  else return "other:misc" end
end
-- calls split by what the site called (dynamic): math.* / string.* / other
-- C function; small Lua leaf (<= 30 bytecodes, no calls, no loops); other
-- Lua; never executed
local function callsub (P, ins)
  if ins.ns == 0 then return "call:cold" end
  if ins.fl & 64 ~= 0 then
    if ins.fl & 128 ~= 0 then return "call:mixed" end
    local nm = P.cname[ins.sc] or "?"
    if nm:match("^math%.") then return "call:math"
    elseif nm:match("^string%.") then return "call:string" end
    return "call:C"
  end
  local q = P.byid[ins.sid]
  if not q then return "call:mixed" end
  if q.size <= 30 then
    for qpc = 0, q.size - 1 do
      local op = q.code[qpc].op
      if op == "CALL" or op == "TAILCALL" or op == "TFORCALL" or op == "FORLOOP" or
         op == "TFORLOOP" or (op == "JMP" and q.code[qpc].sj < 0) then return "call:lua" end
    end
    return "call:leaf"
  end
  return "call:lua"
end
local CAUSES = {"call", "call:math", "call:string", "call:C", "call:leaf", "call:lua",
                "call:mixed", "call:cold", "field", "self", "global", "gfor", "upvalw", "alloc",
                "other:len", "other:bool", "other:return", "other:misc", "inner", "repeat", "notcompiled"}
local PRIO = {["call:math"] = 1, ["call:string"] = 1, ["call:C"] = 1,
              ["call:leaf"] = 1, ["call:lua"] = 1, ["call:mixed"] = 1,
              ["call:cold"] = 1, self = 2, field = 3, global = 4, gfor = 5, alloc = 6,
              upvalw = 7, ["other:len"] = 8, ["other:bool"] = 8, ["other:return"] = 8, ["other:misc"] = 8, inner = 9, ["repeat"] = 10,
              notcompiled = 11, toolong = 12}

-- opcodes that do not write R[A]
local NOWRITE = {}
for op in ([[SETTABUP SETUPVAL SETTABLE SETI SETFIELD EQ LT LE EQK EQI LTI LEI
  GTI GEI TEST JMP RETURN RETURN0 RETURN1 MMBIN MMBINI MMBINK TFORPREP CLOSE
  TBC SETLIST EXTRAARG VARARGPREP]]):gmatch("%S+") do NOWRITE[op] = true end
local function writes(ins, reg)
  if NOWRITE[ins.op] then return false end
  if ins.op == "FORLOOP" or ins.op == "FORPREP" then return reg >= ins.a and reg <= ins.a + 3 end
  if ins.op == "TFORCALL" then return reg >= ins.a + 4 end
  if ins.op == "CALL" then return reg >= ins.a end
  if ins.op == "SELF" then return reg == ins.a or reg == ins.a + 1 end
  if ins.op == "LOADNIL" then return reg >= ins.a and reg <= ins.a + ins.b end
  return reg == ins.a
end
local function tmaskstr(m)
  local t = {}
  local names = {"int", "flt", "tab", "str", "nil", "bool", "fun", "oth"}
  for b = 0, 7 do if m & (1 << b) ~= 0 then t[#t + 1] = names[b + 1] end end
  return #t > 0 and table.concat(t, "|") or "-"
end
local function argclass(m)
  if m == 0 then return "-" end
  if m == 1 then return "int" elseif m == 2 then return "flt"
  elseif m == 3 then return "num" elseif m == 4 then return "tab" end
  return tmaskstr(m)
end

local function readprog(name)
  local P = {list = {}, byid = {}, cname = {}}
  local cur
  for line in io.lines(dir .. "/" .. name .. ".pcc") do
    local tag = line:sub(1, 1)
    if tag == "I" then
      local pc, op, a, b, c, k, bx, sj, ln, cnt, tm, fl, sid, ns, sc, node, past, kn =
        line:match("^I (%d+) (%S+) (%-?%d+) (%-?%d+) (%-?%d+) (%d+) (%d+) (%-?%d+) (%-?%d+) (%d+) (%d+) (%d+) (%-?%d+) (%d+) (%S+) (%-?%d+) (%d+) (%S*)")
      cur.code[tonumber(pc)] = {op = op, a = tonumber(a), b = tonumber(b),
        c = tonumber(c), k = tonumber(k), bx = tonumber(bx), sj = tonumber(sj),
        line = tonumber(ln), cnt = tonumber(cnt), tm = tonumber(tm),
        fl = tonumber(fl), sid = tonumber(sid), ns = tonumber(ns), sc = sc,
        past = tonumber(past), kn = kn}
    elseif tag == "P" then
      local f = {}
      for w in line:gmatch("%S+") do f[#f + 1] = w end
      cur = {id = tonumber(f[2]), src = f[3], ld = tonumber(f[4]),
             ll = tonumber(f[5]), np = tonumber(f[6]), va = tonumber(f[7]),
             ms = tonumber(f[8]), size = tonumber(f[9]),
             nentry = tonumber(f[10]), nret = tonumber(f[11]),
             total = tonumber(f[12]), args = {}, res = {}, code = {}}
      for i = 1, 8 do cur.args[i] = tonumber(f[12 + i]) end
      for i = 1, 4 do cur.res[i] = tonumber(f[20 + i]) end
      cur.key = cur.src .. ":" .. cur.ld .. ":" .. cur.ll .. ":" .. cur.size
      P.list[#P.list + 1] = cur
      P.byid[cur.id] = cur
    elseif tag == "F" then
      local ptr, nm = line:match("^F (%S+) (%S+)")
      if not P.cname[ptr] or nm:match("^_G%.") then P.cname[ptr] = nm:gsub("^_G%.", "") end
    end
  end
  -- JIT side
  local jk, t1, regs = {}, {}, {}
  local f = io.open(dir .. "/" .. name .. ".jl")
  if f then
    for line in f:lines() do
      local tag = line:sub(1, 1)
      if tag == "C" then
        local id, src, ld, ll, sz = line:match("^C (%d+) (.-) (%-?%d+) (%-?%d+) (%d+)$")
        jk[tonumber(id)] = src:gsub("[ \t\n]", "_") .. ":" .. ld .. ":" .. ll .. ":" .. sz
      elseif tag == "N" then
        local id = tonumber(line:match("^N (%d+)"))
        local key = jk[id]
        t1[key] = t1[key] or {}
        for spc, c in line:gmatch(" (%d+):(%d+)") do
          local pc = tonumber(spc); t1[key][pc] = (t1[key][pc] or 0) + tonumber(c)
        end
      elseif tag == "T" then
        local w = {line:match("^(T) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (.-) (%-?%d+)(.*)$")}
        local rest = w[13]
        w[11] = w[11]:gsub(" ", "-")
        w[13] = nil
        for x in rest:gmatch("%S+") do w[#w + 1] = x end
        local key = jk[tonumber(w[2])]
        local r = {head = tonumber(w[3]), e = tonumber(w[4]), state = tonumber(w[5]),
          nentry = tonumber(w[6]), dmiss = tonumber(w[7]), darith = tonumber(w[8]),
          dtable = tonumber(w[9]), dtype = tonumber(w[10]), why = w[11],
          whypc = tonumber(w[12]), dpcs = {}}
        for i = 13, #w do
          local ni, nf = w[i]:match("^R:(%d+):(%d+)$")
          if ni then r.nint, r.nflt = tonumber(ni), tonumber(nf)
          else
            local dp, rs, n = w[i]:match("^(%d+):(%d+):(%d+)$")
            if dp then r.dpcs[#r.dpcs + 1] = {pc = tonumber(dp), reason = tonumber(rs), n = tonumber(n)} end
          end
        end
        regs[key] = regs[key] or {}
        local kk = r.head .. ":" .. r.e
        local old = regs[key][kk]
        if old then old.nentry = old.nentry + r.nentry  -- (several instances)
        else regs[key][kk] = r end
      end
    end
    f:close()
  end
  P.compiled = {}
  for _, k in pairs(jk) do P.compiled[k] = true end
  P.t1, P.regs = t1, regs
  return P
end

local DREASON = {[0] = "entry-guard", "arith", "table", "type"}
local CMPOP = {EQ = 1, LT = 1, LE = 1, EQK = 1, EQI = 1, LTI = 1, LEI = 1,
               GTI = 1, GEI = 1, TEST = 1, TESTSET = 1}

-- loops of one proto
local function findloops(p)
  local loops = {}
  for pc = 0, p.size - 1 do
    local ins = p.code[pc]
    local h, kind
    if ins.op == "FORLOOP" then h, kind = pc + 1 - ins.bx, "for"
    elseif ins.op == "TFORLOOP" then h, kind = pc + 1 - ins.bx, "gfor"
    elseif ins.op == "JMP" and ins.sj < 0 then
      h = pc + 1 + ins.sj
      kind = (pc > 0 and CMPOP[p.code[pc - 1].op]) and "repeat" or "while"
    end
    if h then loops[#loops + 1] = {h = h, e = pc, kind = kind, p = p} end
  end
  for _, l in ipairs(loops) do
    l.depth, l.innermost = 0, true
    for _, m in ipairs(loops) do
      if m ~= l then
        if m.h <= l.h and m.e >= l.e and (m.h < l.h or m.e > l.e) then l.depth = l.depth + 1 end
        if l.h <= m.h and l.e >= m.e and (l.h < m.h or l.e > m.e) then l.innermost = false end
      end
    end
  end
  return loops
end

local WHATIF = {
  {name = "W1 calls to math.*", list = "call:math"},
  {name = "W2 W1 + small Lua leaf calls", list = "call:math call:leaf"},
  {name = "W3 W2 + field get/set, booleans, #, return", list = "call:math call:leaf field other:bool other:len other:return"},
  {name = "W4 W3 + SELF, string.* and any Lua call, inner loops", list = "call:math call:leaf field other:bool other:len other:return self call:string call:lua inner"},
}
for _, wset in ipairs(WHATIF) do
  wset.has = {}
  for k in wset.list:gmatch("%S+") do wset.has[k] = true end
end
local out = {}
local function w(...) out[#out + 1] = table.concat({...}) end

local summary, opp, funcrows, calleerows, fieldrows, giveup, loopsrows =
  {}, {}, {}, {}, {}, {}, {}
local fsum = {}

for _, name in ipairs(progs) do
  local P = readprog(name)
  local total = 0
  for _, p in ipairs(P.list) do total = total + p.total end
  local S = {name = name, total = total, t2 = 0, t2cand1 = 0, rej = {},
             blk = {}, outside = 0, interp = 0}
  local any, sole = {}, {}
  local allloops = {}
  -- per proto
  for _, p in ipairs(P.list) do
    local loops = findloops(p)
    p.loops = loops
    local regs = P.regs[p.key] or {}
    local t1 = P.t1[p.key] or {}
    -- loop status
    for _, l in ipairs(loops) do
      l.prog = name
      local r = regs[l.h .. ":" .. l.e]
      l.reg = r
      l.classes, l.counts = {}, {}
      for pc = l.h, l.e - 1 do
        local op = p.code[pc].op
        if not SUP[op] or (op == "JMP" and p.code[pc].sj < 0) then
          local c = (op == "JMP") and "inner" or blockclass(op)
          if c == "call" then c = callsub(P, p.code[pc]) end
          l.classes[c] = true
          l.counts[op] = (l.counts[op] or 0) + 1
        end
      end
      if l.kind == "repeat" then l.classes["repeat"] = true end
      if l.e - l.h >= 512 then l.classes.toolong = true end
      if not P.compiled[p.key] then l.classes.notcompiled = true end
      if r then
        l.status = r.state == 1 and "compiled" or (r.why ~= "-" and "rejected" or "given-up")
      else
        l.status = "not-candidate"
      end
      l.body, l.iters = 0, p.code[l.h].cnt
      for pc = l.h, l.e do l.body = l.body + p.code[pc].cnt end
      if l.kind == "while" then  -- head runs once more per entry than the back jump
        l.entries = p.code[l.h].cnt - p.code[l.e].cnt
      else  -- for: FORPREP / TFORPREP; repeat: the instruction before the head (approximate)
        l.entries = (l.h > 0) and p.code[l.h - 1].cnt or 0
      end
      l.t1body = 0
      for pc = l.h, l.e do l.t1body = l.t1body + (t1[pc] or 0) end
      l.own = 0
      allloops[#allloops + 1] = l
    end
    -- attribute each pc to its innermost loop
    for pc = 0, p.size - 1 do
      local c = p.code[pc].cnt
      local best
      for _, l in ipairs(loops) do
        if pc >= l.h and pc <= l.e and (not best or (l.e - l.h) < (best.e - best.h)) then best = l end
      end
      p.code[pc].loop = best
      if c > 0 then
        if not best then
          S.outside = S.outside + c
          S.interp = S.interp + (c - math.min(t1[pc] or 0, c))
        else
          best.own = best.own + c
          local t1c = math.min(t1[pc] or 0, c)
          if best.status ~= "compiled" then S.interp = S.interp + (c - t1c) end
          if best.status == "compiled" then
            S.t2 = S.t2 + (c - t1c)
            S.t2cand1 = S.t2cand1 + t1c
            best.t2own = (best.t2own or 0) + (c - t1c)
          elseif best.status == "rejected" or best.status == "given-up" then
            local why = best.status == "rejected" and ("rejected: " .. best.reg.why)
                        or "given up"
            S.rej[why] = (S.rej[why] or 0) + c
          else
            local pick, pp = nil, 99
            for k in pairs(best.classes) do
              if (PRIO[k] or 50) < pp then pick, pp = k, PRIO[k] or 50 end
            end
            if pick and pick:match("^call:") then pick = "call" end
            if pick and pick:match("^other:") then pick = "other" end
            pick = pick or "?"
            S.blk[pick] = (S.blk[pick] or 0) + c
          end
          if best.status == "not-candidate" then
            local n, ncall = 0, 0
            for k in pairs(best.classes) do
              any[k] = (any[k] or 0) + c; n = n + 1
              if k:match("^call:") then ncall = ncall + 1 end
            end
            if n == 1 then for k in pairs(best.classes) do sole[k] = (sole[k] or 0) + c end end
            -- 'call' rows: any kind of call; sole = calls are the only blocker
            if ncall > 0 then
              any.call = (any.call or 0) + c
              if n == ncall then sole.call = (sole.call or 0) + c end
            end
          end
        end
      end
    end
  end
  -- what-if: not-candidate loops whose every blocking class is in a set
  S.whatif = {}
  for wi, set in ipairs(WHATIF) do
    local x = 0
    for _, l in ipairs(allloops) do
      if l.status == "not-candidate" then
        local ok = true
        for k in pairs(l.classes) do if not set.has[k] then ok = false end end
        if ok then x = x + l.own end
      end
    end
    S.whatif[wi] = pct(x, total)
  end
  summary[#summary + 1] = S
  for _, k in ipairs(CAUSES) do
    opp[k] = opp[k] or {}
    if (any[k] or 0) > 0 then
      opp[k][#opp[k] + 1] = {name = name, any = pct(any[k], total), sole = pct(sole[k] or 0, total)}
    end
  end
  -- hottest loops
  table.sort(allloops, function(x, y) return x.own > y.own end)
  S.top = {}
  for i = 1, math.min(3, #allloops) do
    local l = allloops[i]
    if l.own > 0 then
      S.top[#S.top + 1] = string.format("%s:%d %s %s %.0f%%", l.p.src:gsub("^@", ""),
        l.p.code[l.h].line, l.kind, l.status == "not-candidate" and "nc" or l.status,
        pct(l.own, total))
    end
  end
  -- per-loop table rows (loops with >= 0.5% own share)
  for _, l in ipairs(allloops) do
    if pct(l.own, total) >= 0.5 then
      local cl = {}
      for op, n in pairs(l.counts) do cl[#cl + 1] = op .. "x" .. n end
      table.sort(cl)
      local st = l.status
      if l.reg then
        if l.reg.why ~= "-" then
          st = st .. " (" .. l.reg.why .. (l.reg.whypc >= 0 and ("@L" .. l.p.code[l.reg.whypc].line) or "") .. ")"
        end
        st = st .. string.format(" entries %d", l.reg.nentry)
        if l.reg.nint then st = st .. string.format(" regs %d int + %d flt", l.reg.nint, l.reg.nflt) end
        if l.reg.dtable + l.reg.dmiss + l.reg.darith + l.reg.dtype > 0 then
          st = st .. string.format(" deopt m%d/a%d/t%d/y%d", l.reg.dmiss, l.reg.darith, l.reg.dtable, l.reg.dtype)
        end
      else
        local ks = {}
        for k in pairs(l.classes) do ks[#ks + 1] = k end
        table.sort(ks)
        st = "nc: " .. table.concat(ks, ",")
      end
      loopsrows[#loopsrows + 1] = string.format("| %s | %s:%d | %s | %d%s | %d | %s | %s | %d | %.1f | %.1f | %.1f |",
        name, l.p.src:gsub("^@", ""), l.p.code[l.h].line, l.kind, l.depth,
        l.innermost and "i" or "", l.e - l.h + 1, st, table.concat(cl, " "),
        l.iters, l.entries > 0 and l.iters / l.entries or 0, pct(l.body, total),
        pct(l.own, total))
      -- given-up guards
      if l.reg and l.reg.state ~= 1 and #l.reg.dpcs > 0 then
        for _, d in ipairs(l.reg.dpcs) do
          local ins = l.p.code[d.pc]
          local desc = ins and string.format("%s L%d", ins.op, ins.line) or "?"
          local extra = ""
          if ins and (ins.op == "SETTABLE" or ins.op == "SETI" or ins.op == "GETTABLE" or ins.op == "GETI") then
            extra = string.format("value/result types %s; int key outside array part %d of %d execs",
              tmaskstr(ins.tm), ins.past, ins.cnt)
          end
          giveup[#giveup + 1] = string.format("| %s | %s:%d | %s | pc %d %s | %s | %d | %s |", name,
            l.p.src:gsub("^@", ""), l.p.code[l.h].line, l.status, d.pc, desc, DREASON[d.reason] or d.reason, d.n, extra)
        end
      end
      -- callees and fields of not-candidate innermost-attributed loops
      if l.status == "not-candidate" then
        for pc = l.h, l.e - 1 do
          local ins = l.p.code[pc]
          if ins.loop == l and ins.cnt > 0 then
            if ins.op == "CALL" or ins.op == "TAILCALL" then
              -- how the function register was loaded
              local how = "?"
              for q = pc - 1, l.h, -1 do
                local qi = l.p.code[q]
                if writes(qi, ins.a) then
                  how = (qi.op == "SELF" and "SELF:" .. qi.kn) or (qi.op == "GETTABUP" and "global:" .. qi.kn)
                        or (qi.op == "GETFIELD" and "field:" .. qi.kn) or qi.op:lower()
                  break
                end
              end
              local callee
              if ins.fl & 64 ~= 0 then callee = "C " .. (P.cname[ins.sc] or ins.sc)
              elseif ins.sid > 0 then
                local q = P.byid[ins.sid]
                if q then
                  local leaf, hasloop, alloc = true, false, false
                  for qpc = 0, q.size - 1 do
                    local op = q.code[qpc].op
                    if op == "CALL" or op == "TAILCALL" or op == "TFORCALL" then leaf = false end
                    if op == "FORLOOP" or op == "TFORLOOP" or (op == "JMP" and q.code[qpc].sj < 0) then hasloop = true end
                    if CLS[op] == "alloc" then alloc = true end
                  end
                  callee = string.format("Lua %s:%d size %d%s%s%s, %.1f bc/call, args %s -> %s",
                    q.src:gsub("^@", ""), q.ld, q.size, leaf and " leaf" or "", hasloop and " loops" or "",
                    alloc and " allocates" or "", q.nentry > 0 and q.total / q.nentry or 0,
                    argclass(q.args[1]) .. (q.np > 1 and ("," .. argclass(q.args[2])) or "") ..
                    (q.np > 2 and ",..." or ""), argclass(q.res[1]))
                else callee = "Lua ?" end
              else callee = "other" end
              local same = (ins.fl & 16 == 0) and "same closure" or "varying closure"
              calleerows[#calleerows + 1] = {name = name, share = pct(l.own, total), w = ins.cnt,
                s = string.format("| %s | %s:%d | %.1f | L%d %s via %s | %s | %d | %s |", name,
                  l.p.src:gsub("^@", ""), l.p.code[l.h].line, pct(l.own, total), ins.line,
                  ins.op, how, callee, ins.cnt, same)}
            elseif ins.op == "GETFIELD" or ins.op == "SETFIELD" or ins.op == "SELF" then
              local reg = (ins.op == "SETFIELD") and ins.a or ins.b
              local inv = true
              for q = l.h, l.e do if writes(l.p.code[q], reg) then inv = false break end end
              local fl = ins.fl
              fieldrows[#fieldrows + 1] = {name = name, w = ins.cnt,
                s = string.format("| %s | %s:%d | L%d %s .%s | %s | %s | %s | %s | %d |", name,
                  l.p.src:gsub("^@", ""), l.p.code[l.h].line, ins.line, ins.op, ins.kn,
                  inv and "invariant" or "per-iteration",
                  ins.op == "SELF" and "(method)" or tmaskstr(ins.tm),
                  (fl & 512 ~= 0) and "string/non-table" or (fl & 1 ~= 0) and "varies" or "one table",
                  (fl & 2 ~= 0) and "moves" or "stable", ins.cnt)}
            end
          end
        end
      end
    end
  end
  -- function census
  local edges = {}
  for _, p in ipairs(P.list) do
    for pc = 0, p.size - 1 do
      local ins = p.code[pc]
      if (ins.op == "CALL" or ins.op == "TAILCALL") and ins.ns > 0 and ins.sid > 0 then
        edges[p.id] = edges[p.id] or {}
        edges[p.id][ins.sid] = true
      end
    end
  end
  local function reaches(a, b)
    local seen, st = {[a] = true}, {a}
    while #st > 0 do
      local x = table.remove(st)
      for y in pairs(edges[x] or {}) do
        if y == b then return true end
        if not seen[y] then seen[y] = true; st[#st + 1] = y end
      end
    end
    return false
  end
  local FS = {name = name, rec = 0, num = 0, leaf = 0, meth = 0, nsig = 0, nrec = 0}
  for _, p in ipairs(P.list) do
    local share = pct(p.total, total)
    -- callers
    local selfc, fromloop, viaself, viaup, viaglob, viafield, vialocal, ncalls, diff, mutual =
      0, 0, 0, 0, 0, 0, 0, 0, false, false
    for _, q in ipairs(P.list) do
      for pc = 0, q.size - 1 do
        local ins = q.code[pc]
        if (ins.op == "CALL" or ins.op == "TAILCALL") and ins.ns > 0 and ins.sid == p.id then
          ncalls = ncalls + ins.ns
          if ins.fl & 16 ~= 0 then diff = true end
          if q == p then selfc = selfc + ins.ns
          elseif ins.loop then fromloop = fromloop + ins.ns end
          if q ~= p and reaches(p.id, q.id) then mutual = true end
          for r = pc - 1, 0, -1 do
            local qi = q.code[r]
            if writes(qi, ins.a) then
              if qi.op == "SELF" then viaself = viaself + ins.ns
              elseif qi.op == "GETUPVAL" then viaup = viaup + ins.ns
              elseif qi.op == "GETTABUP" then viaglob = viaglob + ins.ns
              elseif qi.op == "GETFIELD" then viafield = viafield + ins.ns
              else vialocal = vialocal + ins.ns end
              break
            end
          end
        end
      end
    end
    local mix, exec, outside, fself = {}, 0, 0, 0
    local leaf = true
    for pc = 0, p.size - 1 do
      local ins = p.code[pc]
      local c = CLS[ins.op] or "other"
      mix[c] = (mix[c] or 0) + ins.cnt
      exec = exec + ins.cnt
      if not ins.loop then outside = outside + ins.cnt end
      if (ins.op == "CALL" or ins.op == "TAILCALL" or ins.op == "TFORCALL") then leaf = false end
      if (ins.op == "GETFIELD" and ins.b == 0) or (ins.op == "SETFIELD" and ins.a == 0) then fself = fself + ins.cnt end
    end
    local numshare = pct((mix.arith or 0) + (mix.cmp or 0) + (mix.move or 0) + (mix.ctl or 0), exec)
    local rec = selfc > 0 or mutual
    local called = ncalls >= 1000  -- "from hot code": at least 1000 calls from Lua
    if rec then FS.rec = FS.rec + p.total end
    -- numeric signature: every parameter only ever int/flt, result int/flt/none
    local nsig = p.np > 0 and p.nentry > 0
    for a = 1, math.min(p.np, 8) do
      if p.args[a] == 0 or p.args[a] & ~3 ~= 0 then nsig = false end
    end
    if p.res[1] & ~3 ~= 0 then nsig = false end
    if nsig and called then FS.nsig = FS.nsig + p.total end
    if nsig and rec then FS.nrec = FS.nrec + p.total end
    if numshare >= 60 and called then FS.num = FS.num + p.total end
    if leaf and p.size <= 20 and fromloop > 0 then FS.leaf = FS.leaf + p.total end
    if viaself > 0 and pct(fself, exec) >= 20 then FS.meth = FS.meth + p.total end
    if share >= 1 then
      local m = {}
      for _, c in ipairs(MIX) do m[#m + 1] = string.format("%.0f", pct(mix[c] or 0, exec)) end
      local args = {}
      for a = 1, math.min(p.np, 4) do args[#args + 1] = argclass(p.args[a]) end
      if p.np > 4 then args[#args + 1] = "..." end
      local how = {}
      if selfc > 0 then how[#how + 1] = string.format("self-rec %.0f%%", pct(selfc, ncalls)) end
      if mutual then how[#how + 1] = "mutual-rec" end
      if fromloop > 0 then how[#how + 1] = string.format("from loop %.0f%%", pct(fromloop, ncalls)) end
      if viaself > 0 then how[#how + 1] = string.format("SELF %.0f%%", pct(viaself, ncalls)) end
      if viaup > 0 then how[#how + 1] = string.format("upval %.0f%%", pct(viaup, ncalls)) end
      if viaglob > 0 then how[#how + 1] = string.format("global %.0f%%", pct(viaglob, ncalls)) end
      if viafield > 0 then how[#how + 1] = string.format("field %.0f%%", pct(viafield, ncalls)) end
      if vialocal > 0 then how[#how + 1] = string.format("local %.0f%%", pct(vialocal, ncalls)) end
      local fromc = p.nentry - ncalls
      if fromc > 0 and p.ld > 0 then how[#how + 1] = string.format("from C/meta %d", fromc) end
      if ncalls > 0 then how[#how + 1] = diff and "varying closure" or "same closure" end
      funcrows[#funcrows + 1] = {name = name, share = share, s = string.format("| %s | %s:%d | %.1f | %.0f | %s | %.0f | %s -> %s | %s | %d | %d | %.1f | %s |",
        name, p.src:gsub("^@", ""), p.ld, share, pct(outside, exec), table.concat(m, "/"),
        numshare, "(" .. table.concat(args, ",") .. ")", argclass(p.res[1]),
        table.concat(how, "; "), p.size, p.nentry, p.nentry > 0 and exec / p.nentry or 0,
        leaf and "leaf" or "")}
    end
  end
  fsum[#fsum + 1] = FS
  FS.total = total
end

-- report
w("## Per program: where executed bytecodes run\n")
w("Shares of all executed bytecodes (instrumented interpreter counts). (a) tier 2 = bytecodes of compiled regions' bodies not counted by tier 1 (also contains the few iterations interpreted before compilation); (a1) bodies of compiled regions run in tier 1 (entry iteration, exits); (b) candidates rejected / given up; (c) innermost enclosing loop is not a candidate, by its first blocking class (priority call > self > field > global > gfor > alloc > upvalw > other > inner > repeat); (d) outside any loop of the executing function. interp = bytecodes not counted by tier 1 outside compiled regions (run by the interpreter: before compilation, never-compiled functions, exits).\n")
w("| program | bytecodes (M) | (a) t2 | (a1) | (b) rejected / given up | (c) not candidate | (d) outside loops | interp | hottest loops (own share) |")
w("|:--|--:|--:|--:|:--|:--|--:|--:|:--|")
for _, S in ipairs(summary) do
  local rj = {}
  for k, v in pairs(S.rej) do rj[#rj + 1] = string.format("%s %.1f", k, pct(v, S.total)) end
  table.sort(rj)
  local bl = {}
  local ks = {}
  for k in pairs(S.blk) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b) return S.blk[a] > S.blk[b] end)
  local csum = 0
  for _, k in ipairs(ks) do
    csum = csum + S.blk[k]
    if pct(S.blk[k], S.total) >= 0.5 then bl[#bl + 1] = string.format("%s %.1f", k, pct(S.blk[k], S.total)) end
  end
  w(string.format("| %s | %.1f | %.1f | %.1f | %s | %.1f: %s | %.1f | %.1f | %s |", S.name, S.total / 1e6,
    pct(S.t2, S.total), pct(S.t2cand1, S.total), #rj > 0 and table.concat(rj, "; ") or "-",
    pct(csum, S.total), table.concat(bl, ", "), pct(S.outside, S.total), pct(S.interp, S.total),
    table.concat(S.top, "; ")))
end

w("\n## Opportunity map: blocking causes of non-candidate loops\n")
w("Per cause: programs where loops (bytecodes attributed to their innermost loop) contain an opcode of that class; 'any' = the loop has this cause among others, 'sole' = it is the only cause. Sorted by the number of programs with 'any' >= 5%.\n")
local rows = {}
for _, k in ipairs(CAUSES) do
  local l = opp[k] or {}
  table.sort(l, function(a, b) return a.any > b.any end)
  local n5, s5 = 0, 0
  for _, e in ipairs(l) do if e.any >= 5 then n5 = n5 + 1 end; if e.sole >= 5 then s5 = s5 + 1 end end
  local t = {}
  for _, e in ipairs(l) do
    if e.any >= 1 then t[#t + 1] = string.format("%s %.0f/%.0f", e.name, e.any, e.sole) end
  end
  rows[#rows + 1] = {k = k, n5 = n5, s5 = s5, s = table.concat(t, ", ")}
end
table.sort(rows, function(a, b) return a.n5 > b.n5 end)
w("| cause | programs any>=5% | programs sole>=5% | programs: any% / sole% (>= 1%) |")
w("|:--|--:|--:|:--|")
for _, r in ipairs(rows) do w(string.format("| %s | %d | %d | %s |", r.k, r.n5, r.s5, r.s)) end

w("\n## What-if: share of bytecodes in not-candidate loops that would pass the static pre-check if these classes were allowed\n")
w("(The loop would still have to type-check: these are upper bounds for tier-2 coverage.)\n")
local hdr, sep = {"| program"}, {"|:--"}
for _, ws in ipairs(WHATIF) do hdr[#hdr + 1] = ws.name; sep[#sep + 1] = "--:" end
w(table.concat(hdr, " | ") .. " |")
w(table.concat(sep, "|") .. "|")
for _, S in ipairs(summary) do
  local r = {"| " .. S.name}
  for wi in ipairs(WHATIF) do r[#r + 1] = string.format("%.1f", S.whatif[wi]) end
  w(table.concat(r, " | ") .. " |")
end
local n3 = {}
for wi in ipairs(WHATIF) do
  n3[wi] = 0
  for _, S in ipairs(summary) do if S.whatif[wi] >= 5 then n3[wi] = n3[wi] + 1 end end
end
w("| programs >= 5% | " .. table.concat(n3, " | ") .. " |")

w("\n## Function census shares (i)-(vi)\n")
w("(i) self- or mutually recursive; (ii) >= 60% arith/compare/move/constant/loop-control bytecodes and called at least 1000 times from Lua code; (iii) leaf, <= 20 bytecodes, called from a loop of another function; (iv) called through SELF with >= 20% of executed bytecodes GETFIELD/SETFIELD on register 0 (self). Shares of executed bytecodes inside those functions (bodies only).\n")
w("(v) numeric signature: every parameter observed only as int/float and the first result int/float/absent, called at least 1000 times from Lua; (vi) = (i) and (v).\n")
w("| program | (i) recursive | (ii) numeric-heavy | (iii) small leaf from loops | (iv) self-field methods | (v) numeric signature | (vi) recursive + numeric signature |")
w("|:--|--:|--:|--:|--:|--:|--:|")
for _, F in ipairs(fsum) do
  w(string.format("| %s | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f |", F.name, pct(F.rec, F.total), pct(F.num, F.total),
    pct(F.leaf, F.total), pct(F.meth, F.total), pct(F.nsig, F.total), pct(F.nrec, F.total)))
end

w("\n## Functions with >= 1% of a program's bytecodes\n")
w("mix = % of the function's executed bytecodes: " .. table.concat(MIX, "/") .. "; num% = arith+cmp+move+ctl; args/result: observed types at entry/return (int, flt, num = int|flt, tab, or the mix).\n")
w("| program | function | share | outside own loops % | mix | num% | args -> result | how called | size | entries | bc/entry | leaf |")
w("|:--|:--|--:|--:|:--|--:|:--|:--|--:|--:|--:|:--|")
local porder = {}
for i, n in ipairs(progs) do porder[n] = i end
table.sort(funcrows, function(a, b)
  if a.name ~= b.name then return porder[a.name] < porder[b.name] end
  return a.share > b.share end)
for _, r in ipairs(funcrows) do w(r.s) end

w("\n## Loops with >= 0.5% of a program's bytecodes\n")
w("depth: nesting (0 = outermost), i = innermost. status: compiled / rejected (reason@line) / given-up / nc (not a candidate: blocking classes). blocking opcodes with static counts. iters = executions of the head; iters/entry = head executions per execution of the instruction before the head; body% includes inner loops, own% only the bytecodes attributed to this loop.\n")
w("| program | head | kind | depth | len | status | blocking opcodes | iters | iters/entry | body% | own% |")
w("|:--|:--|:--|:--|--:|:--|:--|--:|--:|--:|--:|")
for _, r in ipairs(loopsrows) do w(r) end

w("\n## Given-up regions: the guards that failed\n")
w("| program | loop | status | guard | reason | deopts | observed |")
w("|:--|:--|:--|:--|:--|--:|:--|")
for _, r in ipairs(giveup) do w(r) end

w("\n## Calls inside not-candidate loops (call sites executed in the loop's own body)\n")
w("| program | loop | loop own% | site | callee | calls | closure |")
w("|:--|:--|--:|:--|:--|--:|:--|")
table.sort(calleerows, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.w > b.w end)
local seen = {}
for _, r in ipairs(calleerows) do
  seen[r.name] = (seen[r.name] or 0) + 1
  if seen[r.name] <= 8 and r.share >= 1 then w(r.s) end
end

w("\n## Field accesses inside not-candidate loops\n")
w("receiver: invariant = its register is not written in the loop body; value: observed types of the loaded/stored value; table: one table object at that site or several; node: the key's hash node index stable or moving.\n")
w("| program | loop | access | receiver | value | table | node | execs |")
w("|:--|:--|:--|:--|:--|:--|:--|--:|")
table.sort(fieldrows, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.w > b.w end)
seen = {}
for _, r in ipairs(fieldrows) do
  seen[r.name] = (seen[r.name] or 0) + 1
  if seen[r.name] <= 8 then w(r.s) end
end

print(table.concat(out, "\n"))
