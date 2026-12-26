--[[
** $Id: ljitgen.lua $
** Copy-and-patch JIT: stencil extractor, validator and header writer
** See Copyright Notice in lua.h
**
** usage: lua_boot ljitgen.lua ljit_stencils.h OBJ.o [OBJ.o ...]
**
** Reads the ELF64 relocatable objects GCC made from the stencil sources
** ljit_s_*.c (STENCIL_CFLAGS), extracts every function 'jit_st_<NAME>',
** classifies its relocations against the hole table below and writes one
** C header (included only by ljit.c).  Any unknown relocation type,
** unknown '_JIT_' symbol, call to a symbol not declared for JIT use, or a
** misuse of a hole class FAILS the build.  Uses only the Lua 5.5
** standard library (string.unpack).  What depends on the machine is in
** ljitgen_<machine>.lua, loaded for the machine of the first object; the
** interface is described in ljitgen_x86_64.lua.
--]]

local function fail (fmt, ...)
  io.stderr:write("ljitgen: error: ", string.format(fmt, ...), "\n")
  os.exit(1)
end

-------------------------------------------------------------------------------
-- Hole table (single source of truth; order defines enum JIT_HOLE_*).
-- Must match the declarations in ljit_stencil.h.
--   code : native code address (these come first: 'iscodehole', ljit.c)
--   u32  : value in [0, 2^31)
--   s32  : signed 32-bit value, only through JIT_S32
--   u64  : an address, only through JIT_U64
--   data : object in the per-function RW data block, PC-relative only
-------------------------------------------------------------------------------
local HOLES = {
  { "CONT", "code" }, { "SKIP", "code" }, { "TARGET", "code" },
  { "X0", "code" }, { "X1", "code" }, { "X2", "code" }, { "XT", "code" },
  { "POST", "code" },
  { "RA", "u32" }, { "RB", "u32" }, { "RC", "u32" },
  { "A", "u32" }, { "B", "u32" }, { "C", "u32" },
  { "BX", "u32" }, { "AX", "u32" }, { "K", "u32" },
  { "CALLST", "u32" }, { "NPARAMS", "u32" }, { "FSIZE", "u32" },
  { "KO", "u32" }, { "KI", "s32" },
  { "SB", "s32" }, { "SC", "s32" }, { "SBX", "s32" },
  { "KB_HASH", "s32" }, { "KC_HASH", "s32" },
  { "PC0", "u64" }, { "PC1", "u64" },
  { "KB", "data" }, { "KC", "data" }, { "KBX", "data" }, { "KAX", "data" },
  { "T2REF", "u64" },
  { "NCACHE", "data" },
  { "UVB", "u32" },
  { "MUT", "u32" },
  { "TPL", "u64" },
  { "CHANGES", "u64" },
}
local HOLEIDX = {}
for i, h in ipairs(HOLES) do HOLEIDX[h[1]] = { id = i - 1, cls = h[2] } end

-- external symbols stencils may reference:
-- the JIT's own helpers, Lua core internals ('luaX_' with an upper-case
-- letter: never the 'lua_'/'luaL_' API, invariant I16), and the libc functions
-- that GCC may call on its own.
local LIBC = { memcpy = true, memmove = true, memset = true, memcmp = true }
local function helperok (name)
  return name:match("^luaJ_h_") or name:match("^lua%u_") or LIBC[name]
end

-- the machine's part (ljitgen_<name>.lua), by ELF machine number
local MACHINES = { [62] = "x86_64", [183] = "arm64",
                   [243] = "riscv64" }
local M, checkcalls

-------------------------------------------------------------------------------
-- ELF64 reader
-------------------------------------------------------------------------------
local function readelf (path)
  local f = io.open(path, "rb") or fail("cannot open %s", path)
  local data = f:read("a"); f:close()
  if data:sub(1, 4) ~= "\127ELF" or data:byte(5) ~= 2 or data:byte(6) ~= 1 then
    fail("%s: not a little-endian ELF64 file", path)
  end
  local e_type, e_machine = string.unpack("<I2I2", data, 17)
  if e_type ~= 1 then fail("%s: not a relocatable object", path) end
  if not M then
    local name = MACHINES[e_machine] or fail("%s: unsupported machine %d", path, e_machine)
    local dir = arg[0]:match("^(.-)[^/]*$")
    M = dofile(dir .. "ljitgen_" .. name .. ".lua")
    checkcalls = dofile(dir .. "ljitgen_calls.lua")
  end
  if e_machine ~= M.machine then fail("%s: object of another machine", path) end
  local e_shoff = string.unpack("<I8", data, 41)
  local e_shentsize, e_shnum, e_shstrndx = string.unpack("<I2I2I2", data, 59)
  local secs = {}
  for i = 0, e_shnum - 1 do
    local s = { idx = i }
    s.name_off, s.type, s.flags, s.addr, s.offset, s.size, s.link, s.info,
      s.align, s.entsize = string.unpack("<I4I4I8I8I8I8I4I4I8I8", data,
                                         e_shoff + i * e_shentsize + 1)
    secs[i] = s
  end
  local function cstr (base, off) return (string.unpack("z", data, base + off + 1)) end
  for i = 0, e_shnum - 1 do
    secs[i].name = cstr(secs[e_shstrndx].offset, secs[i].name_off)
  end
  local symtab
  for i = 0, e_shnum - 1 do if secs[i].type == 2 then symtab = secs[i] end end
  if not symtab then fail("%s: no symbol table", path) end
  local strtab = secs[symtab.link]
  local syms = {}
  for i = 0, symtab.size // 24 - 1 do
    local s = {}
    s.name_off, s.info, s.other, s.shndx, s.value, s.size =
      string.unpack("<I4BBI2I8I8", data, symtab.offset + i * 24 + 1)
    s.name = cstr(strtab.offset, s.name_off)
    s.type = s.info & 15
    if s.type == 3 then s.name = secs[s.shndx].name end  -- STT_SECTION
    syms[i] = s
  end
  local relas = {}
  for i = 0, e_shnum - 1 do
    local s = secs[i]
    if s.type == 4 then  -- SHT_RELA
      local list = {}
      for j = 0, s.size // 24 - 1 do
        local off, info, addend = string.unpack("<I8I8i8", data, s.offset + j * 24 + 1)
        list[#list + 1] = { offset = off, sym = syms[info >> 32],
                            type = info & 0xffffffff, addend = addend }
      end
      relas[s.info] = list
    elseif s.type == 9 then
      fail("%s: SHT_REL sections are not supported", path)
    end
  end
  return { data = data, secs = secs, syms = syms, relas = relas, path = path }
end

-------------------------------------------------------------------------------
-- Branch shape: re-layout of each stencil from its instructions, as the
-- machine's part describes them.
--  * a branch to an unconditional jump goes straight to its final target
--    (a 'jcc' to a 'jmp HOLE' becomes a 'jcc HOLE');
--  * blocks are re-laid out: the hot trace (from the entry, following
--    GCC's fall-through and unconditional jumps) forms the stencil's
--    main part, so that it ends in its final 'jmp HOLE' (strippable by
--    the emitter); every other block goes to the cold part, which the
--    emitter places after the function's hot code;
--  * local branches are re-encoded (short when they fit), cross-part
--    branches use JIT_T_LOCAL relocations (offset in the virtual image
--    main..cold, 'id' = PC bias).
-- Anything unexpected keeps the stencil as GCC made it.
-------------------------------------------------------------------------------
local function relayout (st, insns, tailed)
  local code, relocs = st.code, st.relocs
  if not insns or #insns == 0 or insns[1].off ~= 0 then return false end
  local n = #code
  local I, byoff = {}, {}
  for k, x in ipairs(insns) do
    local s = x.off
    local e = insns[k + 1] and insns[k + 1].off or n
    if e <= s or e > n then return false end
    local ins = { s = s, len = e - s, rel = {}, mn = x.mn }
    I[k] = ins; byoff[s] = k
  end
  -- attach relocations
  local k = 1
  for _, r in ipairs(relocs) do
    while I[k] and r.offset >= I[k].s + I[k].len do k = k + 1 end
    if not I[k] or r.offset < I[k].s then return false end
    if r.target == "SELF" then return false end
    I[k].rel[#I[k].rel + 1] = r
  end
  for _, ins in ipairs(I) do
    if not M.classify(ins, code) then return false end
    if ins.call and ins.rel[1] and tailed[ins.rel[1].id] then
      fail("%s: stencil %s: %s: not a tail call", st.path, st.name, ins.rel[1].id)
    end
    if ins.dst then
      ins.dst = byoff[ins.dst]
      if not ins.dst then return false end
    end
  end
  -- thread: a branch to an unconditional jump goes to its target
  for _, ins in ipairs(I) do
    if ins.dst then
      local guard = 0
      while true do
        local t = I[ins.dst]
        if t.br ~= "jmp" or guard > #I then break end
        guard = guard + 1
        if t.hole then ins.dst, ins.hole = nil, t.hole; break end
        if t.dst == ins.dst then break end
        ins.dst = t.dst
      end
    end
  end
  -- blocks
  local lead = { [1] = true }
  for k, ins in ipairs(I) do
    if ins.dst then lead[ins.dst] = true end
    if (ins.br or ins.term) and I[k + 1] then lead[k + 1] = true end
  end
  local blocks, bof = {}, {}
  for k = 1, #I do
    if lead[k] then blocks[#blocks + 1] = { first = k, body = {} }; bof[k] = #blocks end
    local b = blocks[#blocks]
    b.body[#b.body + 1] = I[k]
  end
  for bi, b in ipairs(blocks) do
    local last = b.body[#b.body]
    if last.br == "jmp" and last.dst then  -- jump successor
      b.body[#b.body] = nil
      b.fall = bof[last.dst]
    elseif last.term or (last.br == "jmp" and last.hole) then
      b.fall = nil
    else
      b.fall = blocks[bi + 1] and bi + 1  -- nil: falls off the end
      if not b.fall and not last.call then return false end
    end
    for _, ins in ipairs(b.body) do
      if ins.dst then ins.dstb = bof[ins.dst] end
    end
  end
  -- reachability
  local reach, stack = { [1] = true }, { 1 }
  while #stack > 0 do
    local bi = table.remove(stack)
    local b = blocks[bi]
    local function add (t) if t and not reach[t] then reach[t] = true; stack[#stack + 1] = t end end
    add(b.fall)
    for _, ins in ipairs(b.body) do add(ins.dstb) end
  end
  -- slow blocks: calls, stack frames, exits
  local EXITS = { JIT_HOLE_X0 = true, JIT_HOLE_X1 = true, JIT_HOLE_X2 = true,
                  JIT_HOLE_XT = true }
  local slow = {}
  for bi, b in ipairs(blocks) do
    for _, ins in ipairs(b.body) do
      if ins.slow or (ins.tail and ins.term) or
         (ins.br == "jmp" and ins.hole and EXITS[ins.hole.id]) then
        slow[bi] = true
      end
    end
  end
  -- layout: the hot trace, then the cold part: every other chain (one
  -- right after the hot trace would keep its final 'jmp CONT' from
  -- being stripped, a taken jump per execution)
  local placed, hot, cold = {}, {}, {}
  local function chain (bi, list)
    while bi and not placed[bi] do
      placed[bi] = true; list[#list + 1] = bi
      local b = blocks[bi]
      local f = b.fall
      if list == hot and f and slow[f] and not slow[bi] then
        -- leave a slow fall-through successor to the cold part: invert
        -- a final local 'jcc' to a fast block, else end the trace
        local last = b.body[#b.body]
        local d = last and last.br == "jcc" and not last.hole and last.dstb
        if d and not slow[d] and not placed[d] then
          M.invert(last)
          last.dstb, b.fall = f, d
          f = d
        else
          f = nil
        end
      end
      bi = f
    end
  end
  chain(1, hot)
  for bi = 1, #blocks do
    if reach[bi] and not placed[bi] then chain(bi, cold) end
  end
  -- items to encode: per part, a sequence of { ins | jmp to block }
  local parts = { {}, {} }
  for p, list in ipairs({ hot, cold }) do
    local seq = parts[p]
    for j, bi in ipairs(list) do
      local b = blocks[bi]
      b.part = p
      seq[#seq + 1] = { label = bi }
      for _, ins in ipairs(b.body) do seq[#seq + 1] = { ins = ins } end
      if b.fall and list[j + 1] ~= b.fall then
        seq[#seq + 1] = { ins = { br = "jmp", dstb = b.fall, rel = {} } }
      end
    end
  end
  -- relaxation: grow short branches that do not fit
  local long = {}
  local hsize
  local addr = {}
  local function size (e)
    local ins = e.ins
    if not ins then return 0 end
    if ins.br then
      return M.size(ins, ins.hole or blocks[ins.dstb].part ~= e.part or long[e])
    end
    return ins.len
  end
  for p = 1, 2 do
    for _, e in ipairs(parts[p]) do
      e.part = p
      if e.ins then e.ins.cold = p == 2 end
    end
  end
  local converged = false
  for _ = 1, #parts[1] + #parts[2] + 1 do  -- each round grows a branch
    local o = 0
    for p = 1, 2 do
      if p == 2 then hsize = o end
      for _, e in ipairs(parts[p]) do
        e.addr = o
        if e.label then addr[e.label] = o end
        o = o + size(e)
      end
    end
    local grew = false
    for p = 1, 2 do
      for _, e in ipairs(parts[p]) do
        local ins = e.ins
        if ins and ins.br and not ins.hole and not long[e] and
           blocks[ins.dstb].part == p then
          if not M.fits(ins, addr[ins.dstb] - e.addr) then
            long[e] = true; grew = true
          end
        end
      end
    end
    if not grew then converged = true; break end
  end
  if not converged then return false end
  -- encode
  local out, nrel = {}, {}
  for p = 1, 2 do
    for _, e in ipairs(parts[p]) do
      local ins = e.ins
      if ins then
        local a = e.addr
        if ins.br then
          local here = not ins.hole and blocks[ins.dstb].part == p
          local bytes, at, kind, add =
            M.encode(ins, long[e] or not here, here and addr[ins.dstb] - a or nil)
          out[#out + 1] = bytes
          if ins.hole then
            nrel[#nrel + 1] = { offset = a + at, kind = kind, target = "HOLE",
                                id = ins.hole.id, addend = add }
          elseif not here then
            nrel[#nrel + 1] = { offset = a + at, kind = kind, target = "LOCAL",
                                id = tostring(add), addend = addr[ins.dstb] }
          end
        else
          out[#out + 1] = code:sub(ins.s + 1, ins.s + ins.len)
          for _, r in ipairs(ins.rel) do
            local nr = {}
            for kk, v in pairs(r) do nr[kk] = v end
            nr.offset = a + (r.offset - ins.s)
            nrel[#nrel + 1] = nr
          end
        end
      end
    end
  end
  st.code = table.concat(out)
  st.hsize = hsize
  st.relocs = nrel
  table.sort(st.relocs, function (a, b) return a.offset < b.offset end)
  return true
end

-------------------------------------------------------------------------------
-- Extraction and validation of one object
-------------------------------------------------------------------------------
local SHF_WRITE, SHF_ALLOC, SHF_EXEC, SHF_MERGE = 1, 2, 4, 16

-- 'set' accumulates: stencils (by name), helpers, rodata blob, fingerprint
local function extract (elf, set)
  local secs, data, path = elf.secs, elf.data, elf.path
  local robase = {}   -- section index -> offsets of its constants in the rodata blob
  local fp = {}
  local straight = {}  -- names of straight stencils (JIT_STENCIL_STRAIGHT)
  local tailed = {}  -- helpers that must be tail-called (JIT_TAILHELPER)
  local regions  -- are these stencils of regions, with registers of their own?
  for i = 0, #secs do
    local s = secs[i]
    local function notes ()  -- the strings of a section (JIT_NOTE)
      return data:sub(s.offset + 1, s.offset + s.size):gmatch("%Z+")
    end
    if s.name:match("^%.gnu%.lto") then fail("%s: LTO object (use -fno-lto)", path) end
    if s.name == ".ljit.mut" then  -- mutation point names (JIT_MUTATED)
      for name in notes() do
        if not name:match("^[a-z0-9_.]+$") or #name > 47 then
          fail("%s: bad mutation point name '%s'", path, name)
        end
        set.mut[name] = true
      end
    elseif s.name == ".ljit.straight" then
      for name in notes() do straight[name] = true end
    elseif s.name == ".ljit.regions" then regions = true
    elseif s.name == ".ljit.tail" then
      for name in notes() do tailed["JIT_HELPER_" .. name] = true end
    elseif s.name == ".ljit.fp" then
      local p, e = s.offset + 1, s.offset + s.size
      while p <= e do
        local name, np = string.unpack("z", data, p)
        if name == "" then break end  -- (the end, filled up)
        local v; v, p = string.unpack("<i8", data, np)
        fp[#fp + 1] = { name, v }
      end
    elseif s.flags & SHF_ALLOC ~= 0 and s.size > 0 then
      if s.flags & SHF_WRITE ~= 0 then
        fail("%s: writable section '%s' (stencils must not have static data)", path, s.name)
      elseif s.flags & SHF_EXEC ~= 0 then
        if s.name:match("^%.text%.unlikely%.") or s.name:match("^%.text%.cold") then
          fail("%s: cold fragment '%s' (a stencil is one fragment: "
               .. "-fno-reorder-blocks-and-partition)", path, s.name)
        elseif not s.name:match("^%.text%.") then
          fail("%s: code in section '%s' (missing -ffunction-sections?)", path, s.name)
        end
      elseif s.name:match("^%.rodata") then
        if s.flags & 0x20 ~= 0 then fail("%s: strings in '%s'", path, s.name) end
        if elf.relas[i] then
          fail("%s: relocations in '%s' (jump table? use -fno-jump-tables)", path, s.name)
        end
        if s.type ~= 1 then fail("%s: rodata section %s is not PROGBITS", path, s.name) end
        local al = math.max(s.align, 1)
        local pad = (-#set.rodata) % al
        set.rodata = set.rodata .. string.rep("\0", pad)
        -- constants of a size, one of each value (clang leaves that to the linker)
        local n = s.flags & SHF_MERGE ~= 0 and s.entsize > 0 and s.entsize or s.size
        local ro, known = { n = n }, {}
        for o = 0, s.size - 1, n do
          local c = data:sub(s.offset + o + 1, s.offset + o + n)
          if known[c] then ro.merged = true
          else known[c] = #set.rodata; set.rodata = set.rodata .. c end
          ro[o // n] = known[c]
        end
        robase[i] = ro
      elseif s.type ~= 7 then  -- notes (.note.gnu.property) are harmless
        fail("%s: unexpected allocated section '%s'", path, s.name)
      end
    end
  end
  -- fingerprint: all objects must agree
  if #fp == 0 then fail("%s: no .ljit.fp fingerprint (include ljit_stencil.h)", path) end
  if not set.fp then set.fp, set.fpfrom = fp, path
  else
    for i, e in ipairs(fp) do
      local o = set.fp[i]
      if not o or o[1] ~= e[1] or o[2] ~= e[2] then
        fail("%s: layout fingerprint '%s' differs from %s (different -D flags?)",
             path, e[1], set.fpfrom)
      end
    end
  end
  -- stencils
  local instrs = function () end
  if M.instrs then
    instrs = M.instrs(path) or fail("%s: cannot disassemble", path)
  end
  for _, sym in pairs(elf.syms) do
    local name = sym.name:match("^jit_st_([%w_]+)$")
    if name and sym.type == 2 and sym.shndx ~= 0 then
      local sec = secs[sym.shndx]
      if sym.value ~= 0 or sym.size ~= sec.size then
        fail("%s: %s does not own its section (need -ffunction-sections)", path, sym.name)
      end
      if set.stencils[name] then
        fail("%s: stencil %s defined twice (also in %s)", path, sym.name,
             set.stencils[name].path)
      end
      local code = data:sub(sec.offset + 1, sec.offset + sec.size)
      local st = { name = name, code = code, relocs = {}, path = path }
      local relas = elf.relas[sec.idx] or {}
      if M.relocs then
        local new, msg = M.relocs(relas)
        relas = new or fail("%s: %s: %s", path, sym.name, msg)
      end
      for _, r in ipairs(relas) do
        local kind = M.reltypes[r.type] or
          fail("%s: %s: unsupported relocation type %d at +0x%x (symbol %s)",
               path, sym.name, r.type, r.offset, r.sym.name)
        local s = r.sym
        local rec = { offset = r.offset, kind = kind, addend = r.addend }
        local function check (cls)
          local msg = M.check(cls, kind, r.addend)
          if msg then
            fail("%s: %s+0x%x: %s used with %s: %s", path, sym.name, r.offset,
                 s.name, kind, msg)
          end
        end
        local hole = s.name:match("^_JIT_(.*)$")
        if hole then
          local h = HOLEIDX[hole] or
            fail("%s: %s: unknown hole _JIT_%s (see ljit_stencil.h)", path, sym.name, hole)
          rec.target, rec.id = "HOLE", "JIT_HOLE_" .. hole
          check(h.cls)
        elseif s.name:match("^jit_st_") then
          fail("%s: %s references stencil %s (use code holes; -fno-ipa-icf)",
               path, sym.name, s.name)
        elseif s.shndx ~= 0 then  -- defined locally
          if s.shndx == sec.idx then
            rec.target, rec.id, rec.addend = "SELF", "0", s.value + r.addend
          elseif robase[s.shndx] then
            check("rodata")
            local ro = robase[s.shndx]
            if ro.merged and s.type == 3 then
              fail("%s: %s: which constant of '%s'?", path, sym.name, s.name)
            end
            rec.target, rec.id = "RODATA", "0"
            rec.addend = ro[s.value // ro.n] + s.value % ro.n + r.addend
          else
            fail("%s: %s: reference to foreign section '%s'", path, sym.name,
                 secs[s.shndx].name)
          end
        else  -- undefined: helper function or core data
          if not helperok(s.name) then
            fail("%s: %s: reference to '%s', which is not declared for JIT use "
                 .. "(helpers are luaJ_h_* or Lua core luaX_* internals)",
                 path, sym.name, s.name)
          end
          check("func")
          set.helpers[s.name] = true
          rec.target, rec.id = "HELPER", "JIT_HELPER_" .. s.name
        end
        st.relocs[#st.relocs + 1] = rec
      end
      table.sort(st.relocs, function (a, b) return a.offset < b.offset end)
      local ins = instrs(sec.name, code)
      local cold = {}  -- calls of failed assertions, which do not return
      for _, r in ipairs(st.relocs) do
        if r.id == "JIT_HELPER_luaJ_h_assertfail" then cold[r.offset - 1] = true end
      end
      -- (without the texts of instructions: testes-jit/scratchcheck.lua)
      local why = regions and ins and ins[1].mn and checkcalls(name, ins, M.regions, cold)
      if why then fail("%s: %s %s", path, sym.name, why) end
      if not relayout(st, ins, tailed) then
        for _, r in ipairs(st.relocs) do
          if tailed[r.id] then fail("%s: %s: is %s tail-called?", path, sym.name, r.id) end
        end
        if straight[name] and M.instrs then
          fail("%s: straight stencil %s cannot be re-laid out", path, sym.name)
        end
        st.code, st.relocs, st.hsize = code, { table.unpack(st.relocs) }, #code
      end
      code = st.code
      local bad = M.badcode(code)
      if bad then fail("%s: %s %s", path, sym.name, bad) end
      -- final jump (of the main part) to a code hole: strippable
      -- when it targets the next emitted code
      local n = st.hsize
      for _, r in ipairs(st.relocs) do
        if r.target == "HOLE" and M.tail(code, n, r) then st.tail = r.id end
      end
      set.stencils[name] = st
      straight[name] = nil
    end
  end
  local left = next(straight)
  if left then fail("%s: straight note for unknown stencil %s", path, left) end
end

-------------------------------------------------------------------------------
-- Main
-------------------------------------------------------------------------------
local out = arg[1]
if #arg < 2 then fail("usage: lua ljitgen.lua OUT.h OBJ.o ...") end
local set = { stencils = {}, helpers = {}, mut = {}, rodata = "" }
for i = 2, #arg do extract(readelf(arg[i]), set) end
if #set.rodata > 2048 then fail("too many constants for a page ('arenainit')") end

local function sortedkeys (t)
  local l = {}
  for k in pairs(t) do l[#l + 1] = k end
  table.sort(l)
  return l
end
local names, helperlist = sortedkeys(set.stencils), sortedkeys(set.helpers)

local buf = {}
local function w (...) buf[#buf + 1] = string.format(...) end
local function bytes (s)
  local t, lines = {}, {}
  for i = 1, #s do t[i] = string.format("0x%02x,", s:byte(i)) end
  for i = 1, #t, 16 do lines[#lines + 1] = "  " .. table.concat(t, "", i, math.min(i + 15, #t)) end
  return #lines == 0 and "  0" or table.concat(lines, "\n")
end

w("/* Generated by ljitgen.lua from the stencil objects -- DO NOT EDIT */\n\n")
w("#ifndef ljit_stencils_h\n#define ljit_stencils_h\n\n")
w("enum {\n")
for _, h in ipairs(HOLES) do w("  JIT_HOLE_%s,\n", h[1]) end
w("};\n\n")
w("/* external symbols referenced by stencils: X(name) */\n#define JIT_HELPER_LIST(X)")
for _, h in ipairs(helperlist) do w(" \\\n  X(%s)", h) end
w("\n\nenum {\n")
for _, h in ipairs(helperlist) do w("  JIT_HELPER_%s,\n", h) end
w("  JIT_NHELPERS\n};\n\n")
w("enum {\n")
for _, n in ipairs(names) do w("  JIT_ST_%s,\n", n) end
w("  JIT_NSTENCILS\n};\n\n")
-- mutation points of the stencils (JIT_MUTATED, -DLUAJ_MUTATE builds)
w("/* stencil mutation points: X(\"name\") */\n#define JIT_MUTATE_STENCIL_LIST(X)")
for _, n in ipairs(sortedkeys(set.mut)) do w(" \\\n  X(\"%s\")", n) end
w("\n\n")
w("/* the tables below are compiled only into ljit.c */\n")
w("#if defined(JIT_STENCIL_TABLES)\n\n")
-- stencil names: one sorted string blob (no pointers, so no dynamic
-- relocations in a PIE 'lua'); offsets in jit_stencil_noff
do
  local blob, offs, o = {}, {}, 0
  for i, n in ipairs(names) do
    offs[i] = o; blob[i] = n; o = o + #n + 1
  end
  w("static const char jit_stencil_nblob[] =")
  for i = 1, #blob, 4 do
    local t = {}
    for j = i, math.min(i + 3, #blob) do t[#t + 1] = blob[j] .. "\\0" end
    w("\n  \"%s\"", table.concat(t))
  end
  w(";\nstatic const uint32_t jit_stencil_noff[JIT_NSTENCILS] = {\n")
  for i = 1, #offs, 12 do
    w("  %s,\n", table.concat(offs, ",", i, math.min(i + 11, #offs)))
  end
  w("};\n\n")
  -- names to stencils: a hash table at most half full ('luaJ_findstencil')
  local bits, tab = 1, {}
  while 1 << bits < 2 * #names do bits = bits + 1 end
  for i = 0, (1 << bits) - 1 do tab[i] = 0 end
  for i, n in ipairs(names) do
    local h = 0
    for j = 1, #n do h = h * 31 + n:byte(j) & 0xffffffff end
    h = (h * 2654435761 & 0xffffffff) >> (32 - bits)
    while tab[h] ~= 0 do h = h + 1 & (1 << bits) - 1 end
    tab[h] = i
  end
  if #names > 0xffff then fail("too many stencils") end
  w("#define JIT_NAMEBITS\t%d\nstatic const uint16_t jit_byname[] = {\n", bits)
  for i = 0, #tab, 16 do
    w("  %s,\n", table.concat(tab, ",", i, math.min(i + 15, #tab)))
  end
  w("};\n\n")
end
-- fingerprint (all objects agree)
w("/* layout fingerprint of the stencil objects: X(name, value) */\n#define JIT_FP_LIST(X)")
for _, e in ipairs(set.fp) do w(" \\\n  X(%s, %d)", e[1], e[2]) end
w("\n\n")
-- one code blob and one relocation array, each shared between
-- stencils with identical contents (the tier-2 variants repeat a lot),
-- and a table of offsets into them
local total, nrel = 0, 0
local cblob, coff, clen = {}, {}, 0
local function rank (r)  -- the holes first, code first, equal ones together
  return r.target == "HOLE" and HOLEIDX[string.sub(r.id, 10)].id or #HOLES
end
local rlist, roff, rlen = {}, {}, 0
local recs, maxrel = {}, 0
local function chk (v, lo, hi, what, n)
  if v < lo or v > hi then fail("stencil %s: %s %d does not fit the packed tables", n, what, v) end
  return v
end
for _, n in ipairs(names) do
  local st = set.stencils[n]
  total = total + #st.code
  local co = coff[st.code]
  if not co then
    co = clen; coff[st.code] = co
    cblob[#cblob + 1] = st.code; clen = clen + #st.code
  end
  local rk = {}
  table.sort(st.relocs, function (a, b)
    local x, y = rank(a), rank(b)
    if x ~= y then return x < y end
    return a.offset < b.offset
  end)
  for i, r in ipairs(st.relocs) do
    rk[i] = string.format("{%d,JIT_R_%s,JIT_T_%s,%s,%d}", chk(r.offset, 0, 0xffff, "reloc offset", n),
                          r.kind, r.target, r.id, chk(r.addend, -0x8000, 0x7fff, "addend", n))
  end
  local key = table.concat(rk, ",")
  nrel = nrel + #rk
  maxrel = math.max(maxrel, #rk)
  local ro = roff[key]
  if not ro then
    ro = rlen; roff[key] = ro
    for _, e in ipairs(rk) do rlist[#rlist + 1] = e end
    rlen = rlen + #rk
  end
  recs[#recs + 1] = string.format("  { %d, %d, %d, %d, %d, %s },  /* %s */\n",
    co, chk(ro, 0, 0xffff, "reloc index", n), chk(st.hsize, 0, 0xffff, "size", n),
    chk(#st.code - st.hsize, 0, 0xffff, "cold size", n), chk(#st.relocs, 0, 0xffff, "nrel", n),
    st.tail or "-1", n)
end
w("const unsigned char luaJ_stcode[%d] = {\n%s\n};\n", clen, bytes(table.concat(cblob)))
w("const JitReloc luaJ_strel[%d] = {\n", rlen)
for i = 1, #rlist, 4 do w("  %s,\n", table.concat(rlist, ",", i, math.min(i + 3, #rlist))) end
w("};\n")
w("_Static_assert(%d == (JitNRel)%d, \"JitNRel\");\n", maxrel, maxrel)
w("static const JitStencil jit_stencils[JIT_NSTENCILS] = {\n")
for _, l in ipairs(recs) do w("%s", l) end
w("};\n")
w("static const unsigned char jit_rodata[%d] = {\n%s\n};\n\n", math.max(#set.rodata, 1), bytes(set.rodata))
w("#endif\n\n#endif\n")
local f = io.open(out, "w") or fail("cannot write %s", out)
f:write(table.concat(buf)); f:close()
io.stderr:write(string.format("ljitgen: %d stencils, %d code bytes (%d unique), "
  .. "%d relocations (%d unique), %d helpers\n",
  #names, total, clen, nrel, rlen, #helperlist))
