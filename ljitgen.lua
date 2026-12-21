--[[
** $Id: ljitgen.lua $
** Copy-and-patch JIT: stencil extractor, validator and header writer
** See Copyright Notice in lua.h
**
** usage: lua_boot ljitgen.lua -o ljit_stencils.h SET:OBJ.o [SET:OBJ.o ...]
**
** Reads the ELF64 relocatable objects GCC made from the stencil sources
** ljit_s_*.c (STENCIL_CFLAGS), extracts every function 'jit_st_<NAME>',
** classifies its relocations against the hole table below and writes one
** C header (included only by ljit.c).  Any unknown relocation type,
** unknown '_JIT_' symbol, call to a symbol not declared for JIT use, or a
** misuse of a hole class FAILS the build.  Uses only the Lua 5.5
** standard library (string.unpack) and binutils' 'objdump -d' (for
** instruction boundaries: see 'relayout' for the branch-shape pass).
--]]

local function fail (fmt, ...)
  io.stderr:write("ljitgen: error: ", string.format(fmt, ...), "\n")
  os.exit(1)
end

-------------------------------------------------------------------------------
-- Hole table (single source of truth; order defines enum JIT_HOLE_*).
-- Must match the declarations in ljit_stencil.h.
--   code : native code address (rel32 jmp/call/lea, or abs64)
--   u32  : value in [0, 2^31); GCC may fold it into imm32/disp32
--   s32  : signed 32-bit value, only through JIT_S32 (R_X86_64_32S)
--   u64  : any 64-bit value, only through JIT_U64 (R_X86_64_64)
--   data : object in the per-function RW data block, RIP-relative only
-------------------------------------------------------------------------------
local HOLES = {
  { "CONT", "code" }, { "SKIP", "code" }, { "TARGET", "code" },
  { "X0", "code" }, { "X1", "code" }, { "X2", "code" }, { "XT", "code" },
  { "POST", "code" }, { "ENTRY", "code" },
  { "FWDI", "code" }, { "FWDF", "code" },
  { "RA", "u32" }, { "RB", "u32" }, { "RC", "u32" },
  { "A", "u32" }, { "B", "u32" }, { "C", "u32" },
  { "BX", "u32" }, { "AX", "u32" }, { "K", "u32" },
  { "NRES", "u32" }, { "CALLST", "u32" }, { "NPARAMS", "u32" }, { "FSIZE", "u32" },
  { "SB", "s32" }, { "SC", "s32" }, { "SBX", "s32" },
  { "KB_I", "s32" }, { "KB_HASH", "s32" }, { "KC_HASH", "s32" },
  { "PC0", "u64" }, { "PC1", "u64" },
  { "KB", "data" }, { "KC", "data" }, { "KBX", "data" }, { "KAX", "data" },
  { "T2REF", "u64" },
  { "NEXEC", "data" }, { "NCACHE", "data" },
  { "UVB", "u32" },
  { "MUT", "u32" },
  { "CFN", "u64" },
}
local HOLEIDX = {}
for i, h in ipairs(HOLES) do HOLEIDX[h[1]] = { id = i - 1, cls = h[2] } end

-- external symbols stencils may reference (calls or RIP-relative data):
-- the JIT's own helpers, Lua core internals ('luaX_' with an upper-case
-- letter: never the 'lua_'/'luaL_' API, invariant I16), and a few libc
-- functions GCC or the core macros may use.
local LIBC = {
  memcpy = true, memmove = true, memset = true, memcmp = true,
  fmod = true, pow = true, floor = true, ceil = true, ldexp = true,
  frexp = true, sqrt = true, strcoll = true, strlen = true, strcmp = true,
  abort = true,
  -- libm functions of the math library's inline builtins (ljit_s_intr.c)
  sin = true, cos = true, tan = true, asin = true, acos = true,
  atan2 = true, exp = true, log = true,
}
local function helperok (name)
  return name:match("^luaJ_h_") or name:match("^lua%u_") or LIBC[name]
end

-- x86-64 relocation types -> generic kinds (JIT_R_*)
local RELTYPES = {
  [1] = "ABS64",    -- R_X86_64_64
  [2] = "PC32",     -- R_X86_64_PC32
  [4] = "PC32",     -- R_X86_64_PLT32 (no PLT: patched as PC32)
  [10] = "ABS32",   -- R_X86_64_32
  [11] = "ABS32S",  -- R_X86_64_32S
}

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
  if e_machine ~= 62 then fail("%s: unsupported machine %d", path, e_machine) end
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
-- Branch shape (x86-64): re-layout of each stencil from its instruction
-- boundaries (objdump -d, at build time).
--  * a branch to an unconditional jump goes straight to its final target
--    (a 'jcc' to a 'jmp HOLE' becomes a 'jcc HOLE', rel32);
--  * blocks are re-laid out: the hot trace (from the entry, following
--    GCC's fall-through and unconditional jumps) forms the stencil's
--    main part, so that it ends in its final 'jmp HOLE' (strippable by
--    the emitter); every other block (warm or slow) goes to the cold
--    part, which the emitter places after the function's hot code;
--  * local branches are re-encoded (rel8 when they fit), cross-part
--    branches use JIT_T_LOCAL relocations (offset in the virtual image
--    main..cold, 'id' = PC bias).
-- Anything unexpected keeps the stencil as GCC made it.
-------------------------------------------------------------------------------
local function disasm (path)
  local p = io.popen("objdump -d -w --no-show-raw-insn '" .. path .. "' 2>/dev/null")
  if not p then return nil end
  local secs, cur = {}, nil
  for line in p:lines() do
    local sname = line:match("^Disassembly of section (%S+):$")
    if sname then cur = {}; secs[sname] = cur
    elseif cur then
      local off, mn = line:match("^%s*(%x+):\t(.*)$")
      if off then cur[#cur + 1] = { off = tonumber(off, 16), mn = mn } end
    end
  end
  p:close()
  return secs
end

local function s8 (b) return b >= 128 and b - 256 or b end

local function relayout (st, insns, straight)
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
  -- classify
  for _, ins in ipairs(I) do
    local s, b0, b1 = ins.s, code:byte(ins.s + 1), code:byte(ins.s + 2)
    -- control transfers are recognized by their mnemonic after any prefix
    -- ('bnd jmp', 'ds jne', 'notrack jmp', 'rex.W call'...): a prefixed
    -- branch is no known shape, and must not pass as a plain instruction
    local bmn = ins.mn
    repeat
      local m = bmn:gsub("^(%a[%w%.]*)%s+(%a)", function (p, c)
        if p == "bnd" or p == "notrack" or p == "ds" or p == "cs" or p == "ss" or
           p == "es" or p == "data16" or p == "addr32" or p:match("^rex") then
          return c
        end
      end, 1)
      local changed = m ~= bmn; bmn = m
    until not changed
    local isj = bmn:match("^j") or bmn:match("^loop") or bmn:match("^ret") or
                bmn:match("^call") or bmn:match("^xbegin")
    -- a PC-relative operand with no relocation refers to this very code
    -- (a local label: computed goto, ...); it would be stale once moved
    if #ins.rel == 0 and (bmn:match("%(%%rip%)") or
                          (isj and not bmn:match("%*") and not bmn:match("^ret") and
                           (bmn:match("^call") or bmn:match("^xbegin")))) then
      return false
    end
    if isj and bmn ~= ins.mn then return false end  -- prefixed branch
    local function holerel (at)
      local r = ins.rel[1]
      if #ins.rel == 1 and r.offset == s + at and r.target == "HOLE" and
         r.kind == "PC32" and r.addend == -4 and ins.len == at + 4 then
        return r
      end
    end
    local function helperrel (at)  -- tail jump to a helper (M9)
      local r = ins.rel[1]
      return #ins.rel == 1 and r.offset == s + at and
             r.target == "HELPER" and ins.len == at + 4
    end
    if b0 == 0xe9 and ins.len == 5 and helperrel(1) then
      ins.term, ins.tail = true, true  -- copied as is, with its relocation
    elseif b0 == 0x0f and b1 and b1 >= 0x80 and b1 <= 0x8f and
           ins.len == 6 and helperrel(2) then
      ins.tail = true  -- conditional tail jump: copied as is, falls through
    elseif b0 == 0xeb and ins.len == 2 and #ins.rel == 0 then
      ins.br, ins.dst = "jmp", s + 2 + s8(b1)
    elseif b0 == 0xe9 and ins.len == 5 then
      if #ins.rel == 0 then
        ins.br, ins.dst = "jmp", s + 5 + string.unpack("<i4", code, s + 2)
      else
        local r = holerel(1)
        if not r then return false end
        ins.br, ins.hole, ins.term = "jmp", r, true
      end
    elseif b0 >= 0x70 and b0 <= 0x7f and ins.len == 2 and #ins.rel == 0 then
      ins.br, ins.cc, ins.dst = "jcc", b0 & 15, s + 2 + s8(b1)
    elseif b0 == 0x0f and b1 and b1 >= 0x80 and b1 <= 0x8f and ins.len == 6 then
      ins.br, ins.cc = "jcc", b1 & 15
      if #ins.rel == 0 then
        ins.dst = s + 6 + string.unpack("<i4", code, s + 3)
      else
        ins.hole = holerel(2)
        if not ins.hole then return false end
      end
    elseif b0 == 0xc3 and ins.len == 1 then
      ins.term = true
    elseif b0 == 0xff and ins.mn:match("^jmp%s+%*") then
      ins.term = true
    elseif b0 == 0x0f and b1 == 0x0b then
      ins.term = true
    elseif isj and not bmn:match("^call") then
      return false  -- unknown branch shape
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
      if not b.fall and not (last.mn:match("^call")) then return false end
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
  -- slow blocks: calls, stack frames, exits; warm: reachable from the
  -- entry without entering a slow block
  local EXITS = { JIT_HOLE_X0 = true, JIT_HOLE_X1 = true, JIT_HOLE_X2 = true,
                  JIT_HOLE_XT = true }
  local slow = {}
  for bi, b in ipairs(blocks) do
    for _, ins in ipairs(b.body) do
      local mn = ins.mn or ""
      if mn:match("^call") or mn:match("^push") or mn:match("^ret") or
         (ins.tail and ins.term) or
         mn:match("^sub%s+%S+,%%rsp$") or
         (ins.br == "jmp" and ins.hole and EXITS[ins.hole.id]) then
        slow[bi] = true
      end
    end
  end
  local warm = { [1] = true }
  stack = { 1 }
  while #stack > 0 do
    local b = blocks[table.remove(stack)]
    local function add (t)
      if t and not warm[t] and not slow[t] then warm[t] = true; stack[#stack + 1] = t end
    end
    add(b.fall)
    for _, ins in ipairs(b.body) do add(ins.dstb) end
  end
  -- a warm block that can only end in slow blocks is cold too: keep
  -- warm only the blocks that reach a fast exit (a hole other than X*)
  -- through warm blocks
  local fastend = {}
  for bi, b in ipairs(blocks) do
    for _, ins in ipairs(b.body) do
      if (ins.hole and not EXITS[ins.hole.id]) or
         (ins.term and not (ins.mn or ""):match("^ret")) then
        fastend[bi] = true
      end
    end
  end
  local useful, grew = {}, true
  while grew do
    grew = false
    for bi, b in ipairs(blocks) do
      if warm[bi] and not useful[bi] then
        local ok = fastend[bi] or (b.fall and useful[b.fall])
        for _, ins in ipairs(b.body) do
          if ins.dstb and useful[ins.dstb] then ok = true end
        end
        if ok then useful[bi] = true; grew = true end
      end
    end
  end
  -- layout: the hot trace, then the cold part: every other chain (M10:
  -- warm chains placed after the hot trace kept its final 'jmp CONT'
  -- from being stripped, a taken jump per execution, e.g. GETTABLE's
  -- integer-key path; in the cold part they take the same two jumps as
  -- before).  'straight' only makes a failed re-layout fatal now.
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
          last.cc, last.dstb, b.fall = last.cc ~ 1, f, d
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
      if ins.hole or blocks[ins.dstb].part ~= e.part or long[e] then
        return ins.br == "jmp" and 5 or 6
      end
      return 2
    end
    return ins.len
  end
  for p = 1, 2 do for _, e in ipairs(parts[p]) do e.part = p end end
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
          local d = addr[ins.dstb] - (e.addr + 2)
          if d < -128 or d > 127 then long[e] = true; grew = true end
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
          local op = ins.br == "jmp" and "\xe9" or string.char(0x0f, 0x80 | ins.cc)
          if ins.hole then
            out[#out + 1] = op .. "\0\0\0\0"
            nrel[#nrel + 1] = { offset = a + #op, kind = "PC32", target = "HOLE",
                                id = ins.hole.id, addend = -4 }
          elseif blocks[ins.dstb].part ~= p then
            out[#out + 1] = op .. "\0\0\0\0"
            nrel[#nrel + 1] = { offset = a + #op, kind = "PC32", target = "LOCAL",
                                id = "-4", addend = addr[ins.dstb] }
          elseif long[e] then
            out[#out + 1] = op .. string.pack("<i4", addr[ins.dstb] - (a + #op + 4))
          else
            local sop = ins.br == "jmp" and 0xeb or (0x70 | ins.cc)
            out[#out + 1] = string.char(sop) .. string.pack("<i1", addr[ins.dstb] - (a + 2))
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
local SHF_WRITE, SHF_ALLOC, SHF_EXEC = 1, 2, 4

-- 'set' accumulates: stencils (by name), helpers, rodata blob, fingerprint
local function extract (elf, set)
  local secs, data, path = elf.secs, elf.data, elf.path
  local robase = {}   -- section index -> offset in the set's rodata blob
  local fp = {}
  local straight = {}  -- names of straight stencils (JIT_STENCIL_STRAIGHT)
  for i = 0, #secs do
    local s = secs[i]
    if s.name:match("^%.gnu%.lto") then fail("%s: LTO object (use -fno-lto)", path) end
    if s.name == ".ljit.mut" then  -- mutation point names (JIT_MUTATED)
      local p, e = s.offset + 1, s.offset + s.size
      set.mut = set.mut or {}
      while p <= e do
        local name; name, p = string.unpack("z", data, p)
        if not name:match("^[a-z0-9_.]+$") or #name > 47 then
          fail("%s: bad mutation point name '%s'", path, name)
        end
        set.mut[name] = true
      end
    elseif s.name == ".ljit.straight" then
      local p, e = s.offset + 1, s.offset + s.size
      while p <= e do
        local name; name, p = string.unpack("z", data, p)
        straight[name] = true
      end
    elseif s.name == ".ljit.fp" then
      local p, e = s.offset + 1, s.offset + s.size
      while p <= e do
        local name, np = string.unpack("z", data, p)
        local v; v, p = string.unpack("<i8", data, np)
        fp[#fp + 1] = { name, v }
      end
    elseif s.flags & SHF_ALLOC ~= 0 and s.size > 0 then
      if s.flags & SHF_WRITE ~= 0 then
        fail("%s: writable section '%s' (stencils must not have static data)", path, s.name)
      elseif s.flags & SHF_EXEC ~= 0 then
        if s.name:match("^%.text%.unlikely%.") or s.name:match("^%.text%.cold") then
          fail("%s: cold fragment '%s' (stencils are single-fragment for now: "
               .. "-fno-reorder-blocks-and-partition)", path, s.name)
        elseif not s.name:match("^%.text%.") then
          fail("%s: code in section '%s' (missing -ffunction-sections?)", path, s.name)
        end
      elseif s.name:match("^%.rodata") then
        if elf.relas[i] then
          fail("%s: relocations in '%s' (jump table? use -fno-jump-tables)", path, s.name)
        end
        if s.type ~= 1 then fail("%s: rodata section %s is not PROGBITS", path, s.name) end
        local al = math.max(s.align, 1)
        local pad = (-#set.rodata) % al
        set.rodata = set.rodata .. string.rep("\0", pad)
        robase[i] = #set.rodata
        set.rodata = set.rodata .. data:sub(s.offset + 1, s.offset + s.size)
        if al > set.rodata_align then set.rodata_align = al end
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
  local dis = disasm(path) or fail("%s: cannot run objdump -d", path)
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
      if code:sub(1, 4) == "\xf3\x0f\x1e\xfa" then
        fail("%s: %s starts with endbr64 (use -fcf-protection=none)", path, sym.name)
      end
      local st = { name = name, code = code, relocs = {}, path = path }
      for _, r in ipairs(elf.relas[sec.idx] or {}) do
        local kind = RELTYPES[r.type] or
          fail("%s: %s: unsupported relocation type %d at +0x%x (symbol %s)",
               path, sym.name, r.type, r.offset, r.sym.name)
        local s = r.sym
        local rec = { offset = r.offset, kind = kind, addend = r.addend }
        local hole = s.name:match("^_JIT_(.*)$")
        if hole then
          local h = HOLEIDX[hole] or
            fail("%s: %s: unknown hole _JIT_%s (see ljit_stencil.h)", path, sym.name, hole)
          rec.target, rec.id = "HOLE", "JIT_HOLE_" .. hole
          if h.cls == "code" then
            if kind ~= "PC32" and kind ~= "ABS64" then
              fail("%s: %s: code hole %s used with %s", path, sym.name, hole, kind)
            end
          elseif h.cls == "data" then
            if kind ~= "PC32" then
              fail("%s: %s: data hole %s used with %s (only RIP-relative; use JIT_DADDR)",
                   path, sym.name, hole, kind)
            end
          elseif kind == "PC32" then
            fail("%s: %s: value hole %s used PC-relatively", path, sym.name, hole)
          elseif h.cls == "u64" and kind ~= "ABS64" then
            fail("%s: %s: 64-bit hole %s got %s (use JIT_U64)", path, sym.name, hole, kind)
          elseif h.cls == "s32" and kind ~= "ABS32S" then
            fail("%s: %s: signed hole %s got %s (use JIT_S32)", path, sym.name, hole, kind)
          elseif h.cls == "u32" and kind == "ABS64" then
            fail("%s: %s: u32 hole %s got %s", path, sym.name, hole, kind)
          elseif h.cls == "u32" and kind == "ABS32" and r.addend < 0 then
            fail("%s: %s: hole %s%d in zero-extending reloc (use JIT_S32)",
                 path, sym.name, hole, r.addend)
          end
        elseif s.name:match("^jit_st_") then
          fail("%s: %s references stencil %s (use code holes; -fno-ipa-icf)",
               path, sym.name, s.name)
        elseif s.shndx ~= 0 then  -- defined locally
          if s.shndx == sec.idx then
            rec.target, rec.id, rec.addend = "SELF", "0", s.value + r.addend
          elseif robase[s.shndx] then
            if kind ~= "PC32" then
              fail("%s: %s: absolute %s reference to rodata '%s'",
                   path, sym.name, kind, secs[s.shndx].name)
            end
            rec.target, rec.id = "RODATA", "0"
            rec.addend = robase[s.shndx] + s.value + r.addend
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
          if kind ~= "PC32" then
            fail("%s: %s: external symbol %s used with %s (only rel32 calls or "
                 .. "RIP-relative access)", path, sym.name, s.name, kind)
          end
          set.helpers[s.name] = true
          rec.target, rec.id = "HELPER", "JIT_HELPER_" .. s.name
        end
        st.relocs[#st.relocs + 1] = rec
      end
      table.sort(st.relocs, function (a, b) return a.offset < b.offset end)
      if not relayout(st, dis[sec.name], straight[name]) then
        if straight[name] then fail("%s: straight stencil %s cannot be re-laid out", path, sym.name) end
        st.code, st.relocs, st.hsize = code, { table.unpack(st.relocs) }, #code
      end
      code = st.code
      -- trailing 'jmp rel32' (of the main part) to a code hole: strippable
      -- when it targets the next emitted code
      local n = st.hsize
      for _, r in ipairs(st.relocs) do
        if r.offset == n - 4 and r.target == "HOLE" and r.kind == "PC32" and
           r.addend == -4 and code:byte(n - 4) == 0xe9 then
          st.tail = r.id
        end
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
local out
local sets, setorder = {}, {}
do
  local i = 1
  while i <= #arg do
    local a = arg[i]
    if a == "-o" then out = arg[i + 1]; i = i + 2
    else
      local sname, obj = a:match("^([%w_]+):(.+)$")
      if not sname then fail("bad argument '%s' (want SET:OBJ.o)", a) end
      if not sets[sname] then
        sets[sname] = { stencils = {}, helpers = {}, rodata = "", rodata_align = 16 }
        setorder[#setorder + 1] = sname
      end
      extract(readelf(obj), sets[sname])
      i = i + 1
    end
  end
end
if not out or #setorder == 0 then
  fail("usage: lua ljitgen.lua -o OUT.h SET:OBJ.o ...")
end

local names, allhelpers = nil, {}
for _, sname in ipairs(setorder) do
  local set = sets[sname]
  local ns = {}
  for n in pairs(set.stencils) do ns[#ns + 1] = n end
  table.sort(ns)
  if not names then names = ns
  elseif table.concat(ns, ",") ~= table.concat(names, ",") then
    fail("stencil sets '%s' and '%s' define different stencils", setorder[1], sname)
  end
  for h in pairs(set.helpers) do allhelpers[h] = true end
end
local helperlist = {}
for h in pairs(allhelpers) do helperlist[#helperlist + 1] = h end
table.sort(helperlist)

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
w("  JIT_NHOLES\n};\n\n")
w("/* external symbols referenced by stencils: X(name) */\n#define JIT_HELPER_LIST(X)")
for _, h in ipairs(helperlist) do w(" \\\n  X(%s)", h) end
w("\n\nenum {\n")
for _, h in ipairs(helperlist) do w("  JIT_HELPER_%s,\n", h) end
w("  JIT_NHELPERS\n};\n\n")
w("enum {\n")
for _, n in ipairs(names) do w("  JIT_ST_%s,\n", n) end
w("  JIT_NSTENCILS\n};\n\n")
-- mutation points of the stencils (JIT_MUTATED, -DLUAJ_MUTATE builds)
do
  local m = {}
  for n in pairs(sets[setorder[1]].mut or {}) do m[#m + 1] = n end
  table.sort(m)
  w("/* stencil mutation points: X(\"name\") */\n#define JIT_MUTATE_STENCIL_LIST(X)")
  for _, n in ipairs(m) do w(" \\\n  X(\"%s\")", n) end
  w("\n\n")
end
w("/* the tables below are compiled only into ljit.c */\n")
w("#if defined(JIT_STENCIL_TABLES)\n\n")
w("static const unsigned char jit_hole_class[JIT_NHOLES] = {\n")
for _, h in ipairs(HOLES) do w("  JIT_HC_%s,  /* %s */\n", h[2]:upper(), h[1]) end
w("};\n\n")
w("static const char *const jit_hole_names[JIT_NHOLES] = {\n")
for _, h in ipairs(HOLES) do w("  \"%s\",\n", h[1]) end
w("};\n\n")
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
end
-- fingerprint (from the first set; all objects agree)
w("/* layout fingerprint of the stencil objects: X(name, value) */\n#define JIT_FP_LIST(X)")
for _, e in ipairs(sets[setorder[1]].fp) do w(" \\\n  X(%s, %d)", e[1], e[2]) end
w("\n\n")
-- per set: one code blob and one relocation array, each shared between
-- stencils with identical contents (the tier-2 variants repeat a lot),
-- and a packed stencil table of offsets into them (ljit.c expands it to
-- JitStencil once, at startup)
local total, ucode, urel, nrel = 0, 0, 0, 0
local function chk (v, lo, hi, what, n)
  if v < lo or v > hi then fail("stencil %s: %s %d does not fit the packed tables", n, what, v) end
  return v
end
for _, sname in ipairs(setorder) do
  local set = sets[sname]
  local cblob, coff, clen = {}, {}, 0
  local rlist, roff, rlen = {}, {}, 0
  local recs = {}
  for _, n in ipairs(names) do
    local st = set.stencils[n]
    total = total + #st.code
    local co = coff[st.code]
    if not co then
      co = clen; coff[st.code] = co
      cblob[#cblob + 1] = st.code; clen = clen + #st.code
    end
    local rk = {}
    for i, r in ipairs(st.relocs) do
      rk[i] = string.format("{%d,JIT_R_%s,JIT_T_%s,%s,%d}", chk(r.offset, 0, 0xffff, "reloc offset", n),
                            r.kind, r.target, r.id, chk(r.addend, -0x8000, 0x7fff, "addend", n))
    end
    local key = table.concat(rk, ",")
    nrel = nrel + #rk
    local ro = roff[key]
    if not ro then
      ro = rlen; roff[key] = ro
      for _, e in ipairs(rk) do rlist[#rlist + 1] = e end
      rlen = rlen + #rk
    end
    recs[#recs + 1] = string.format("  { %d, %d, %d, %d, %d, %s },  /* %s */\n",
      co, chk(ro, 0, 0xffff, "reloc index", n), chk(st.hsize, 0, 0xffff, "size", n),
      chk(#st.code - st.hsize, 0, 0xffff, "cold size", n), chk(#st.relocs, 0, 0xff, "nrel", n),
      st.tail or "-1", n)
  end
  ucode, urel = ucode + clen, urel + rlen
  w("static const unsigned char jit_%s_code[%d] = {\n%s\n};\n", sname, clen,
    bytes(table.concat(cblob)))
  w("static const JitReloc jit_%s_rel[%d] = {\n", sname, math.max(rlen, 1))
  for i = 1, #rlist, 4 do w("  %s,\n", table.concat(rlist, ",", i, math.min(i + 3, #rlist))) end
  if rlen == 0 then w("  {0,0,0,0,0}\n") end
  w("};\n")
  w("static const JitStencilRec jit_%s_rec[JIT_NSTENCILS] = {\n", sname)
  for _, l in ipairs(recs) do w("%s", l) end
  w("};\n")
  w("static JitStencil jit_%s_st[JIT_NSTENCILS];  /* expanded by ljit.c */\n", sname)
  w("static const unsigned char jit_%s_rodata[] __attribute__((aligned(%d))) = {\n%s\n};\n",
    sname, math.max(set.rodata_align, 16), bytes(set.rodata))
  w("static const JitStencilSet jit_%s_set = {\n  \"%s\", jit_%s_st, jit_%s_rec, jit_%s_code, jit_%s_rel,\n"
    .. "  jit_%s_rodata, %d, %d\n};\n\n",
    sname, sname, sname, sname, sname, sname, sname, #set.rodata, math.max(set.rodata_align, 16))
end
w("#endif\n\n#endif\n")
local f = io.open(out, "w") or fail("cannot write %s", out)
f:write(table.concat(buf)); f:close()
io.stderr:write(string.format("ljitgen: %d stencils, %d sets, %d code bytes (%d unique), "
  .. "%d relocations (%d unique), %d helpers\n",
  #names, #setorder, total, ucode, nrel, urel, #helperlist))
