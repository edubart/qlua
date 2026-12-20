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
** standard library (string.unpack).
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
  { "POST", "code" }, { "ENTRY0", "code" },
  { "RA", "u32" }, { "RB", "u32" }, { "RC", "u32" },
  { "A", "u32" }, { "B", "u32" }, { "C", "u32" },
  { "BX", "u32" }, { "AX", "u32" }, { "K", "u32" },
  { "NRES", "u32" }, { "CALLST", "u32" }, { "NPARAMS", "u32" }, { "FSIZE", "u32" },
  { "SB", "s32" }, { "SC", "s32" }, { "SBX", "s32" }, { "SJ", "s32" },
  { "KB_I", "s32" }, { "KC_I", "s32" }, { "KB_HASH", "s32" }, { "KC_HASH", "s32" },
  { "PC0", "u64" }, { "PC1", "u64" }, { "PC2", "u64" },
  { "KB", "data" }, { "KC", "data" }, { "KBX", "data" }, { "KAX", "data" },
  { "NEXEC", "data" }, { "NCACHE", "data" },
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
-- Extraction and validation of one object
-------------------------------------------------------------------------------
local SHF_WRITE, SHF_ALLOC, SHF_EXEC = 1, 2, 4

-- 'set' accumulates: stencils (by name), helpers, rodata blob, fingerprint
local function extract (elf, set)
  local secs, data, path = elf.secs, elf.data, elf.path
  local robase = {}   -- section index -> offset in the set's rodata blob
  local fp = {}
  for i = 0, #secs do
    local s = secs[i]
    if s.name:match("^%.gnu%.lto") then fail("%s: LTO object (use -fno-lto)", path) end
    if s.name == ".ljit.fp" then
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
      -- trailing 'jmp rel32' to a code hole: strippable when it targets
      -- the next emitted code
      local n = #code
      for _, r in ipairs(st.relocs) do
        if r.offset == n - 4 and r.target == "HOLE" and r.kind == "PC32" and
           r.addend == -4 and code:byte(n - 4) == 0xe9 then
          st.tail = r.id
        end
      end
      set.stencils[name] = st
    end
  end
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
w("/* the tables below are compiled only into ljit.c */\n")
w("#if defined(JIT_STENCIL_TABLES)\n\n")
w("static const unsigned char jit_hole_class[JIT_NHOLES] = {\n")
for _, h in ipairs(HOLES) do w("  JIT_HC_%s,  /* %s */\n", h[2]:upper(), h[1]) end
w("};\n\n")
w("static const char *const jit_hole_names[JIT_NHOLES] = {\n")
for _, h in ipairs(HOLES) do w("  \"%s\",\n", h[1]) end
w("};\n\n")
w("static const char *const jit_stencil_names[JIT_NSTENCILS + 1] = {\n")
for _, n in ipairs(names) do w("  \"%s\",\n", n) end
w("  NULL\n};\n\n")
-- fingerprint (from the first set; all objects agree)
w("/* layout fingerprint of the stencil objects: X(name, value) */\n#define JIT_FP_LIST(X)")
for _, e in ipairs(sets[setorder[1]].fp) do w(" \\\n  X(%s, %d)", e[1], e[2]) end
w("\n\n")
local total = 0
for _, sname in ipairs(setorder) do
  local set = sets[sname]
  for _, n in ipairs(names) do
    local st = set.stencils[n]
    total = total + #st.code
    w("static const unsigned char jit_%s_code_%s[] = {  /* %d bytes */\n%s\n};\n",
      sname, n, #st.code, bytes(st.code))
    if #st.relocs > 0 then
      w("static const JitReloc jit_%s_rel_%s[] = {\n", sname, n)
      for _, r in ipairs(st.relocs) do
        w("  { %d, JIT_R_%s, JIT_T_%s, %s, %d },\n", r.offset, r.kind, r.target, r.id, r.addend)
      end
      w("};\n")
    end
  end
  w("static const JitStencil jit_%s_stencils[JIT_NSTENCILS] = {\n", sname)
  for _, n in ipairs(names) do
    local st = set.stencils[n]
    w("  { jit_%s_code_%s, %s, %d, %d, %s },  /* %s */\n", sname, n,
      #st.relocs > 0 and string.format("jit_%s_rel_%s", sname, n) or "NULL",
      #st.code, #st.relocs, st.tail or "-1", n)
  end
  w("};\n")
  w("static const unsigned char jit_%s_rodata[] __attribute__((aligned(%d))) = {\n%s\n};\n",
    sname, math.max(set.rodata_align, 16), bytes(set.rodata))
  w("static const JitStencilSet jit_%s_set = {\n  \"%s\", jit_%s_stencils, jit_%s_rodata, %d, %d\n};\n\n",
    sname, sname, sname, sname, #set.rodata, math.max(set.rodata_align, 16))
end
w("#endif\n\n#endif\n")
local f = io.open(out, "w") or fail("cannot write %s", out)
f:write(table.concat(buf)); f:close()
io.stderr:write(string.format("ljitgen: %d stencils, %d sets, %d code bytes, %d helpers\n",
  #names, #setorder, total, #helperlist))
