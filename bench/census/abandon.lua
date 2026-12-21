-- Census of abandonment: what tier 2 leaves to tier 1 and why, weighted by
-- how often the reason actually happens.  Joins the instrumented
-- interpreter's per-pc counts and per-loop iteration records (<prog>.pcc:
-- 'L' lines, see pcc.h pcc_loop) with the JIT's loop file (<prog>.jl,
-- LUA_JIT_LOOPS).  usage: lua bench/census/abandon.lua <dir> prog...
--
-- Per loop the interpreter records, for every iteration (one execution of
-- its back-edge pc), the set of BLOCKING pcs (opcodes outside tier 2's
-- static whitelist, as in pcc_t2ok) that ran since the head; and, at the
-- first back-edge of every instance of the loop, the int/float tags of the
-- frame's slots (the types tier 2 would compile with / guard on entry).

local dir = assert(arg[1], "usage: abandon.lua <dir> prog...")
local progs = {}
for i = 2, #arg do progs[#progs + 1] = arg[i] end
local function pct(x, tot) return tot > 0 and 100 * x / tot or 0 end

-- blocking class of a pc (cf. census.lua)
local function blockclass(P, ins)
  local op = ins.op
  if op == "CALL" or op == "TAILCALL" then
    if ins.ns == 0 then return "call:cold" end
    if ins.fl & 64 ~= 0 then
      if ins.fl & 128 ~= 0 then return "call:mixed" end
      local nm = P.cname[ins.sc] or "?"
      if nm:match("^math%.") then return "call:math"
      elseif nm:match("^string%.") then return "call:string" end
      return "call:C"
    end
    return "call:lua"
  end
  if op == "GETFIELD" or op == "SETFIELD" then return "field"
  elseif op == "SELF" then return "self"
  elseif op == "TFORCALL" or op == "TFORPREP" or op == "TFORLOOP" then return "gfor"
  elseif op == "SETUPVAL" then return "upvalw"
  elseif op == "GETTABUP" or op == "SETTABUP" then return "global"
  elseif op == "NEWTABLE" or op == "CLOSURE" or op == "CONCAT" or op == "SETLIST" or op == "EXTRAARG" then return "alloc"
  elseif op == "FORPREP" or op == "FORLOOP" or op == "JMP" then return "inner"
  elseif op == "LEN" then return "len"
  elseif op == "LOADTRUE" or op == "LOADFALSE" or op == "LFALSESKIP" or op == "NOT" or op == "TESTSET" then return "bool"
  elseif op == "RETURN" or op == "RETURN0" or op == "RETURN1" then return "return"
  else return "misc" end
end
local CLASSES = {"call:math", "call:string", "call:C", "call:lua", "call:mixed", "call:cold",
                 "field", "self", "global", "gfor", "upvalw", "alloc", "len", "bool", "return",
                 "inner", "misc", "untracked"}

-- registers an instruction reads (for the slots that matter at a loop head)
local function reads(ins)
  local op, a, b, c, k = ins.op, ins.a, ins.b, ins.c, ins.k
  local r = {}
  local function add(x) r[#r + 1] = x end
  local function range(x, n) for j = x, x + n - 1 do add(j) end end
  if op == "MOVE" or op == "UNM" or op == "BNOT" or op == "NOT" or op == "LEN" or op == "TESTSET" then add(b)
  elseif op:match("K$") and op ~= "LOADK" and op ~= "EQK" and op ~= "GETTABUP" then add(b)
  elseif op:match("I$") and (op == "ADDI" or op == "SHRI" or op == "SHLI") then add(b)
  elseif op == "ADD" or op == "SUB" or op == "MUL" or op == "DIV" or op == "MOD" or op == "IDIV"
      or op == "POW" or op == "BAND" or op == "BOR" or op == "BXOR" or op == "SHL" or op == "SHR"
      or op == "GETTABLE" then add(b); add(c)
  elseif op == "EQ" or op == "LT" or op == "LE" then add(a); add(b)
  elseif op == "EQK" or op == "EQI" or op == "LTI" or op == "LEI" or op == "GTI" or op == "GEI" or op == "TEST" then add(a)
  elseif op == "GETI" or op == "GETFIELD" or op == "SELF" then add(b)
  elseif op == "SETTABLE" then add(a); add(b); if k == 0 then add(c) end
  elseif op == "SETI" or op == "SETFIELD" then add(a); if k == 0 then add(c) end
  elseif op == "SETUPVAL" or op == "SETTABUP" then if op == "SETUPVAL" then add(a) elseif k == 0 then add(c) end
  elseif op == "FORLOOP" or op == "FORPREP" then range(a, 3)
  elseif op == "TFORCALL" or op == "TFORPREP" then range(a, 4)
  elseif op == "TFORLOOP" then add(a + 2)
  elseif op == "CALL" or op == "TAILCALL" then range(a, b > 0 and b or 1)
  elseif op == "RETURN" then range(a, b > 0 and b - 1 or 1)
  elseif op == "RETURN1" then add(a)
  elseif op == "CONCAT" then range(a, b)
  elseif op == "SETLIST" then range(a, b > 0 and b + 1 or 1)
  end
  return r
end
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
-- slots whose first access in the body (pc order) is a read: the values
-- the region takes from the frame (approximates 'live at the head and used')
local function entryslots(p, h, e)
  local seen, used = {}, {}
  for pc = h, e do
    local ins = p.code[pc]
    for _, s in ipairs(reads(ins)) do
      if not seen[s] then seen[s] = true; used[s] = true end
    end
    for s = 0, math.min(p.ms, 64) - 1 do
      if not seen[s] and writes(ins, s) then seen[s] = true end
    end
  end
  return used
end

local function readprog(name)
  local P = {list = {}, cname = {}}
  local cur
  for line in io.lines(dir .. "/" .. name .. ".pcc") do
    local tag = line:sub(1, 1)
    if tag == "I" then
      local pc, op, a, b, c, k, bx, sj, ln, cnt, tm, fl, sid, ns, sc =
        line:match("^I (%d+) (%S+) (%-?%d+) (%-?%d+) (%-?%d+) (%d+) (%d+) (%-?%d+) (%-?%d+) (%d+) (%d+) (%d+) (%-?%d+) (%d+) (%S+)")
      cur.code[tonumber(pc)] = {op = op, a = tonumber(a), b = tonumber(b), c = tonumber(c),
        k = tonumber(k), bx = tonumber(bx), sj = tonumber(sj), line = tonumber(ln),
        cnt = tonumber(cnt), tm = tonumber(tm), fl = tonumber(fl), sid = tonumber(sid),
        ns = tonumber(ns), sc = sc}
    elseif tag == "P" then
      local f = {}
      for x in line:gmatch("%S+") do f[#f + 1] = x end
      cur = {src = f[3]:gsub("^@", ""), ld = tonumber(f[4]), ll = tonumber(f[5]),
             ms = tonumber(f[8]), size = tonumber(f[9]), total = tonumber(f[12]),
             code = {}, loops = {}}
      cur.key = f[3] .. ":" .. cur.ld .. ":" .. cur.ll .. ":" .. cur.size
      P.list[#P.list + 1] = cur
    elseif tag == "L" then
      local w = {}
      for x in line:gmatch("%S+") do w[#w + 1] = x end
      local l = {h = tonumber(w[2]), e = tonumber(w[3]), iters = tonumber(w[4]),
                 unknown = tonumber(w[5]), sigover = tonumber(w[6]), tover = tonumber(w[7]),
                 nblkall = tonumber(w[8]), blk = {}, sig = {}, tsig = {}}
      for i = 9, #w do
        local x = w[i]
        if x:sub(1, 1) == "b" then l.blk[#l.blk + 1] = tonumber(x:sub(2))
        elseif x:sub(1, 1) == "s" then
          local m, n = x:match("^s(%x+):(%d+)$")
          l.sig[#l.sig + 1] = {m = tonumber(m, 16), n = tonumber(n)}
        else
          local ti, tf, n, be = x:match("^t(%x+):(%x+):(%d+):(%d+)$")
          l.tsig[#l.tsig + 1] = {ti = tonumber(ti, 16), tf = tonumber(tf, 16), n = tonumber(n), be = tonumber(be)}
        end
      end
      cur.loops[#cur.loops + 1] = l
    elseif tag == "F" then
      local ptr, nm = line:match("^F (%S+) (%S+)")
      if not P.cname[ptr] or nm:match("^_G%.") then P.cname[ptr] = nm:gsub("^_G%.", "") end
    end
  end
  -- JIT side (cf. census.lua)
  local jk, t1, regs, compiled = {}, {}, {}, {}
  local f = io.open(dir .. "/" .. name .. ".jl")
  if f then
    for line in f:lines() do
      local tag = line:sub(1, 1)
      if tag == "C" then
        local id, src, ld, ll, sz = line:match("^C (%d+) (.-) (%-?%d+) (%-?%d+) (%d+)$")
        jk[tonumber(id)] = src:gsub("[ \t\n]", "_") .. ":" .. ld .. ":" .. ll .. ":" .. sz
        compiled[jk[tonumber(id)]] = true
      elseif tag == "N" then
        local key = jk[tonumber(line:match("^N (%d+)"))]
        t1[key] = t1[key] or {}
        for spc, c in line:gmatch(" (%d+):(%d+)") do
          local pc = tonumber(spc); t1[key][pc] = (t1[key][pc] or 0) + tonumber(c)
        end
      elseif tag == "T" then
        local id, head, e, state, nent, dm, da, dt, dy, why, whypc, rest =
          line:match("^T (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (.-) (%-?%d+)(.*)$")
        local key = jk[tonumber(id)]
        local r = {state = tonumber(state), nentry = tonumber(nent), d = {tonumber(dm), tonumber(da),
          tonumber(dt), tonumber(dy)}, why = why, whypc = tonumber(whypc), dpcs = {}}
        for x in rest:gmatch("%S+") do
          local dp, rs, n = x:match("^(%d+):(%d+):(%d+)$")
          if dp then r.dpcs[#r.dpcs + 1] = {pc = tonumber(dp), reason = tonumber(rs), n = tonumber(n)} end
        end
        regs[key] = regs[key] or {}
        local kk = head .. ":" .. e
        local old = regs[key][kk]
        if old then  -- several instances of the Proto
          old.nentry = old.nentry + r.nentry
          for i = 1, 4 do old.d[i] = old.d[i] + r.d[i] end
        else regs[key][kk] = r end
      end
    end
    f:close()
  end
  P.t1, P.regs, P.compiled = t1, regs, compiled
  -- back-edges that share a head (a loop with several back jumps): one
  -- loop, with the longest range; its blocker list extends the others'
  -- (both in pc order from the head), so their signature bits agree
  for _, p in ipairs(P.list) do
    local byh, merged = {}, {}
    for _, l in ipairs(p.loops) do
      local m = byh[l.h]
      if not m then byh[l.h] = l; merged[#merged + 1] = l; l.ends = {l.e}
      else
        local big, small = m, l
        if l.e > m.e then big, small = l, m end
        big.ends = m.ends; big.ends[#big.ends + 1] = l.e
        big.iters = m.iters + l.iters
        big.unknown, big.sigover, big.tover = m.unknown + l.unknown, m.sigover + l.sigover, m.tover + l.tover
        for _, sg in ipairs(small.sig) do big.sig[#big.sig + 1] = sg end
        for _, ts in ipairs(small.tsig) do big.tsig[#big.tsig + 1] = ts end
        if big ~= m then
          for i, x in ipairs(merged) do if x == m then merged[i] = big end end
          byh[l.h] = big
        end
      end
    end
    p.loops = merged
  end
  return P
end

local out = {}
local function w(...) out[#out + 1] = table.concat({...}) end
local TH = {0.01, 0.05, 0.25}
local DREASON = {[0] = "entry-guard", "arith", "table", "type"}

local s4n = {loops = 0, own = 0, multi = 0}
local s1, s1cls, ex1, s2, s3, s4, s4rows, s5 = {}, {}, {}, {}, {}, {}, {}, {}
local clsagg = {}  -- class -> {own, clean-own, nprog}
for _, name in ipairs(progs) do
  local P = readprog(name)
  local total = 0
  for _, p in ipairs(P.list) do total = total + p.total end
  -- attribute pcs to innermost loops
  local S = {name = name, total = total, nc = 0, ncrep = 0, elig = {0, 0, 0}, eligup = {0, 0, 0},
             clean = 0, rej = {}, gave = 0}
  local pcls = {}
  for _, p in ipairs(P.list) do
    local regs = P.regs[p.key] or {}
    local t1 = P.t1[p.key] or {}
    for _, l in ipairs(p.loops) do
      l.own = 0
      for _, e in ipairs(l.ends) do l.reg = l.reg or regs[l.h .. ":" .. e] end
      l.isrepeat = false  -- some back-edge is a JMP right after a test
      for _, e in ipairs(l.ends) do
        local o = e > 0 and p.code[e - 1].op or ""
        if p.code[e].op == "JMP" and (o:match("^EQ") or o:match("^L[TE]") or
            o:match("^G[TE]I") or o == "TEST" or o == "TESTSET") then l.isrepeat = true end
      end
      l.notcompiled = not P.compiled[p.key]
      l.t1body, l.body = 0, 0
      for pc = l.h, l.e do l.t1body = l.t1body + (t1[pc] or 0); l.body = l.body + p.code[pc].cnt end
    end
    for pc = 0, p.size - 1 do
      local best
      for _, l in ipairs(p.loops) do
        if pc >= l.h and pc <= l.e and (not best or (l.e - l.h) < (best.e - best.h)) then best = l end
      end
      if best then best.own = best.own + p.code[pc].cnt end
    end
    for _, l in ipairs(p.loops) do
      local where = string.format("%s:%d", p.src, p.code[l.h].line)
      if l.own > 0 and not l.reg then
        -- 1. not a candidate
        S.nc = S.nc + l.own
        if l.isrepeat or l.notcompiled or l.e - l.h >= 512 then S.ncrep = S.ncrep + l.own end
        do
          local known = l.iters - l.unknown - l.sigover
          local nb = #l.blk
          local bits = {}  -- bit -> {pc, class, iterations it ran}
          for b = 1, nb do
            bits[b - 1] = {pc = l.blk[b], cls = blockclass(P, p.code[l.blk[b]]), n = 0}
          end
          if l.nblkall > nb then bits[63] = {pc = -1, cls = "untracked", n = 0} end
          local clsn, cleann = {}, 0
          for _, sg in ipairs(l.sig) do
            if sg.m == 0 then cleann = cleann + sg.n end
            local seen = {}
            for b, bb in pairs(bits) do
              if sg.m & (1 << b) ~= 0 then
                bb.n = bb.n + sg.n
                if not seen[bb.cls] then seen[bb.cls] = true; clsn[bb.cls] = (clsn[bb.cls] or 0) + sg.n end
              end
            end
          end
          local it = l.iters > 0 and l.iters or 1
          local cleanf = cleann / it  -- unknown / overflow iterations count as dirty
          S.clean = S.clean + l.own * cleanf
          -- per class: share of iterations on which no blocker of that class ran
          local present = {}
          for _, bb in pairs(bits) do present[bb.cls] = true end
          for c in pairs(present) do
            local a = clsagg[c] or {own = 0, free = 0, progs = {}}
            clsagg[c] = a
            a.own = a.own + l.own
            a.free = a.free + l.own * (1 - ((clsn[c] or 0) + l.unknown + l.sigover) / it)
            a.progs[name] = (a.progs[name] or 0) + l.own
          end
          -- thresholds: every blocker runs on under t of the iterations
          local maxrate = 0
          for _, bb in pairs(bits) do
            local rate = (bb.n + l.unknown + l.sigover) / it
            bb.rate = rate
            if rate > maxrate then maxrate = rate end
          end
          for ti, t in ipairs(TH) do
            if maxrate < t then
              S.elig[ti] = S.elig[ti] + l.own * cleanf
              S.eligup[ti] = S.eligup[ti] + l.own
            end
          end
          -- examples: hot loops whose blockers are all rarer than 25%
          if maxrate < 0.25 and nb > 0 then
            local bl = {}
            local list = {}
            for _, bb in pairs(bits) do list[#list + 1] = bb end
            table.sort(list, function(x, y) return x.rate > y.rate end)
            for i = 1, math.min(#list, 5) do
              local bb = list[i]
              local ins = bb.pc >= 0 and p.code[bb.pc]
              local what = ins and (ins.op .. " L" .. ins.line) or "untracked"
              if ins and (ins.op == "CALL" or ins.op == "TAILCALL") and ins.fl & 64 ~= 0 then
                what = what .. " " .. (P.cname[ins.sc] or "C?")
              elseif ins and (ins.op == "GETTABUP" or ins.op == "GETFIELD" or ins.op == "SETFIELD") then
                what = what .. string.format(" (%s)", ins.op)
              end
              bl[#bl + 1] = string.format("%s [%s] %.2f%%", what, bb.cls, 100 * bb.rate)
            end
            if #list > 5 then bl[#bl + 1] = string.format("+%d more", #list - 5) end
            local st = {}
            if l.isrepeat then st[#st + 1] = "closed by a test" end
            if l.notcompiled then st[#st + 1] = "function never compiled" end
            ex1[#ex1 + 1] = {share = pct(l.own, total), s = string.format("| %s | %s | %.1f | %d | %.1f | %.2f | %s | %s |",
              name, where, pct(l.own, total), l.iters, 100 * cleanf, 100 * maxrate,
              #st > 0 and table.concat(st, ", ") or "-", table.concat(bl, "; "))}
          end
        end
      elseif l.own > 0 and l.reg then
        local r = l.reg
        if r.state ~= 1 and r.why ~= "-" then
          -- 2. rejected
          local ins = r.whypc >= 0 and p.code[r.whypc]
          s2[#s2 + 1] = {share = pct(l.own, total), s = string.format("| %s | %s | %s | %s | %.1f | %.1f | %.1f |",
            name, where, r.why, ins and string.format("pc %d %s L%d", r.whypc, ins.op, ins.line) or "-",
            pct(l.own, total), pct(l.body, total), pct(l.t1body, total))}
          S.rej[r.why] = (S.rej[r.why] or 0) + l.own
        else
          -- 3/5. compiled (or given up): deopts, tier-1 continuation
          local nd = r.d[1] + r.d[2] + r.d[3] + r.d[4]
          local entries = (l.h > 0) and p.code[l.h - 1].cnt or 0
          if p.code[l.e].op == "JMP" then entries = p.code[l.h].cnt - p.code[l.e].cnt end
          local iterlen = l.iters > 0 and l.body / l.iters or 0
          -- tier-1 body executions minus one first iteration per instance
          local first = math.min(l.t1body, entries * iterlen)
          local rest = l.t1body - first
          if r.state ~= 1 then S.gave = S.gave + l.t1body end
          if nd > 0 or r.state ~= 1 then
            local g = {}
            for _, d in ipairs(r.dpcs) do
              local di = p.code[d.pc]
              g[#g + 1] = string.format("%s pc %d %s L%d x%d", DREASON[d.reason] or d.reason, d.pc,
                di and di.op or "?", di and di.line or -1, d.n)
            end
            s3[#s3 + 1] = {share = pct(l.own, total), s = string.format("| %s | %s | %s | %d | m%d/a%d/t%d/y%d | %.4f | %s | %.2f | %.1f |",
              name, where, r.state == 1 and "on" or "given up", r.nentry, r.d[1], r.d[2], r.d[3], r.d[4],
              r.nentry > 0 and nd / r.nentry or 0, table.concat(g, "; "), pct(l.t1body, total),
              nd > 0 and rest / nd or 0)}
          end
          if nd - r.d[1] > 0 then
            s5[#s5 + 1] = {share = pct(l.own, total), s = string.format("| %s | %s | %d | %.1f | %.1f | %.1f | %.2f |",
              name, where, nd - r.d[1], iterlen, rest / (nd), pct(rest, total), pct(l.own, total))}
          end
          -- 4. entry types
          local used = entryslots(p, l.h, l.e)
          if #l.tsig > 0 then
            s4n.loops = s4n.loops + 1; s4n.own = s4n.own + l.own
            local function key(ts)
              local k = {}
              for s = 0, 63 do
                if used[s] then
                  k[#k + 1] = (ts.ti & (1 << s) ~= 0) and "i" or (ts.tf & (1 << s) ~= 0) and "f" or "-"
                else k[#k + 1] = "." end
              end
              return table.concat(k)
            end
            local first = l.tsig[1]
            local fk = key(first)
            local groups, ninst, nbe = {}, 0, 0
            for _, ts in ipairs(l.tsig) do
              local k = key(ts)
              groups[k] = groups[k] or {n = 0, be = 0}
              groups[k].n = groups[k].n + ts.n
              groups[k].be = groups[k].be + ts.be + ts.n
              ninst = ninst + ts.n
            end
            -- instances that miss the compile-time types on a guarded
            -- (numeric at compile time) slot
            local miss, missbe, gl = 0, 0, {}
            for k, gr in pairs(groups) do
              local m = false
              for s = 1, #k do
                local c0 = fk:sub(s, s)
                if (c0 == "i" or c0 == "f") and k:sub(s, s) ~= c0 then m = true end
              end
              if m then miss = miss + gr.n; missbe = missbe + gr.be end
              gl[#gl + 1] = {k = k, n = gr.n, be = gr.be, m = m}
            end
            table.sort(gl, function(x, y) return x.be > y.be end)
            local top = gl[1]
            if miss > 0 or #gl > 1 then
              s4n.multi = s4n.multi + 1
              local desc = {}
              for i = 1, math.min(#gl, 3) do
                local slots = {}
                for s = 1, #gl[i].k do
                  local c = gl[i].k:sub(s, s)
                  if c ~= "." then slots[#slots + 1] = (s - 1) .. c end
                end
                desc[#desc + 1] = string.format("%s%s %d inst/%d be", gl[i].k == fk and "*" or "",
                  table.concat(slots, ","), gl[i].n, gl[i].be)
              end
              s4rows[#s4rows + 1] = {share = pct(l.own, total), s = string.format("| %s | %s | %s | %d | %d | %d | %d | %s | %d | %s |",
                name, where, r.state == 1 and "on" or (r.why ~= "-" and "rejected" or "given up"),
                ninst, #gl, miss, missbe, top.k == fk and "yes" or "NO", r.d[1], table.concat(desc, "; "))}
            end
          end
        end
      end
    end
  end
  s1[#s1 + 1] = S
end

w("## 1. Cold-path blockers in loops that are not candidates\n")
w("Loops with no tier-2 candidate record, bytecodes attributed to the innermost loop ('own'). A loop's iteration = one execution of its back-edge pc; a blocker = a pc outside tier 2's static whitelist (`pcc_t2ok`: `supported()` + CLOSE + one-argument one-result CALL; a backward JMP = inner loop). Iterations a recursive call of the same function interleaves with are counted as dirty. Loops closed by a test (`repeat`, or a `while` whose back jump follows a test), in a function tier 1 never compiled, or over 512 bytecodes are never selected whatever their body: they are counted (third column) and included in the eligibility columns. Eligible at t = every blocker of the loop runs on under t of its iterations; 'clean' = own bytecodes x fraction of iterations on which no blocker ran (what a region with exits at the blockers would run); 'upper' = all own bytecodes of those loops.\n")
w("| program | not-cand. % | of which closed by a test / never compiled / too long | clean iterations, all nc loops | eligible <1%: clean / upper | <5% | <25% |")
w("|:--|--:|--:|--:|:--|:--|:--|")
local sum = {0, 0, 0, 0, 0, 0}
for _, S in ipairs(s1) do
  w(string.format("| %s | %.1f | %.1f | %.1f | %.1f / %.1f | %.1f / %.1f | %.1f / %.1f |", S.name,
    pct(S.nc, S.total), pct(S.ncrep, S.total), pct(S.clean, S.total),
    pct(S.elig[1], S.total), pct(S.eligup[1], S.total), pct(S.elig[2], S.total), pct(S.eligup[2], S.total),
    pct(S.elig[3], S.total), pct(S.eligup[3], S.total)))
  for i = 1, 3 do sum[i] = sum[i] + pct(S.elig[i], S.total) end
end
w(string.format("| mean | | | | %.2f | %.2f | %.2f |", sum[1] / #s1, sum[2] / #s1, sum[3] / #s1))
local n5 = {0, 0, 0}
for _, S in ipairs(s1) do for i = 1, 3 do if pct(S.elig[i], S.total) >= 1 then n5[i] = n5[i] + 1 end end end
w(string.format("| programs >= 1%% | | | | %d | %d | %d |", n5[1], n5[2], n5[3]))

w("\n### Per blocking class: share of iterations on which no blocker of the class runs\n")
w("Over not-candidate loops containing the class (weighted by the loops' own bytecodes); 'free' = own bytecodes x fraction of iterations free of the class.\n")
w("| class | own bytecodes in loops with it (M) | iterations free of it % | programs (own% of program in such loops) |")
w("|:--|--:|--:|:--|")
local cl = {}
for c, a in pairs(clsagg) do cl[#cl + 1] = c end
table.sort(cl, function(x, y) return clsagg[x].own > clsagg[y].own end)
local totals = {}
for _, S in ipairs(s1) do totals[S.name] = S.total end
for _, c in ipairs(cl) do
  local a = clsagg[c]
  local pl = {}
  for n, v in pairs(a.progs) do if pct(v, totals[n]) >= 1 then pl[#pl + 1] = {n = n, v = pct(v, totals[n])} end end
  table.sort(pl, function(x, y) return x.v > y.v end)
  local ps = {}
  for _, e in ipairs(pl) do ps[#ps + 1] = string.format("%s %.0f", e.n, e.v) end
  w(string.format("| %s | %.1f | %.1f | %s |", c, a.own / 1e6, pct(a.free, a.own), table.concat(ps, ", ")))
end

w("\n### Hottest not-candidate loops whose every blocker runs on under 25% of iterations\n")
w("blockers: op, line, class, share of iterations on which it ran (5 most frequent).\n")
w("| program | loop | own % | iterations | clean iterations % | max blocker rate % | also structural | blockers |")
w("|:--|:--|--:|--:|--:|--:|:--|:--|")
table.sort(ex1, function(a, b) return a.share > b.share end)
for i, r in ipairs(ex1) do if r.share >= 0.2 then w(r.s) end end

w("\n## 2. Rejected candidates\n")
w("why/pc: the JIT's reason and the pc being lowered (LUA_JIT_LOOPS). body% includes inner loops; t1 body%: bytecodes of the body run by tier 1.\n")
w("| program | loop | reason | pc | own % | body % | t1 body % |")
w("|:--|:--|:--|:--|--:|--:|--:|")
table.sort(s2, function(a, b) return a.share > b.share end)
for _, r in ipairs(s2) do w(r.s) end

w("\n## 3. Regions with guard failures (deopts) or given up\n")
w("deopts by reason m(entry miss)/a(arith)/t(table)/y(type); per entry = all deopts / region entries; guards: first 4 failing guard pcs with counts; t1 body%: body bytecodes run by tier 1 (first iterations of every instance + continuations); t1/deopt: tier-1 body bytecodes beyond one first iteration per instance, per deopt.\n")
w("| program | loop | state | entries | deopts | per entry | guards | t1 body % | t1 bc / deopt |")
w("|:--|:--|:--|--:|:--|--:|:--|--:|--:|")
table.sort(s3, function(a, b) return a.share > b.share end)
for _, r in ipairs(s3) do w(r.s) end

w("\n## 4. Entry types of candidate loops\n")
w("Types of the slots the region reads before writing (pc order), at the first back-edge of each instance of the loop (where tier 1 enters the region; i = int, f = float, - = other). The first instance's types are the compile-time types (marked *). miss = instances whose types differ on a slot that was int/float at compile time (the entry guard fails on every back-edge of such an instance); be = back-edges of those instances; first = most common? = is the compile-time signature the one with the most back-edges; JIT m = entry-guard deopts counted by the JIT. Only loops with more than one signature.\n")
w(string.format("Candidate loops with entry-type records: %d (%.0fM own bytecodes); with more than one signature on the slots they read: %d.\n", s4n.loops, s4n.own / 1e6, s4n.multi))
w("| program | loop | state | instances | signatures | miss inst. | miss be | first = most common | JIT m | signatures (slot+type, instances/back-edges) |")
w("|:--|:--|:--|--:|--:|--:|--:|:--|--:|:--|")
table.sort(s4rows, function(a, b) return a.share > b.share end)
for _, r in ipairs(s4rows) do w(r.s) end

w("\n## 5. Re-entry after a mid-iteration exit\n")
w("Deopts other than entry misses (each leaves the region inside an iteration; tier 1 runs to the back-edge, whose probe re-enters). t1 bc/deopt = tier-1 body bytecodes beyond one first iteration per instance, per deopt (an estimate of the bytecodes run before re-entry); iteration length = body bytecodes per head execution.\n")
w("| program | loop | mid-iteration deopts | iteration length | t1 bc / deopt | those bytecodes % of program | loop own % |")
w("|:--|:--|--:|--:|--:|--:|--:|")
table.sort(s5, function(a, b) return a.share > b.share end)
for _, r in ipairs(s5) do w(r.s) end

print(table.concat(out, "\n"))
