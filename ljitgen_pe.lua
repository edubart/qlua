--[[
** $Id: ljitgen_pe.lua $
** Copy-and-patch JIT on Windows: finish a stencil object that objcopy
** converted from PE (COFF) to ELF, so that ljitgen.lua and the tests read
** what they read elsewhere
** See Copyright Notice in lua.h
**
** usage: lua_boot ljitgen_pe.lua OBJ.o      (rewrites OBJ.o)
**
** A relocation of PE adds to the field, and a PC-relative one counts from
** its end: both go to the addend.  PE has one kind for 32 bits: those that the
** CPU sign-extends (displacements, and immediates of 64-bit instructions) get
** the other one of ELF, as by the assembler for ELF.
** '.text$name' becomes '.text.name'.  A section of code ends in 'nop's, up to
** 16 bytes: they go, and its function gets the size of the section.
--]]

local instrs = dofile("ljitgen_x86_64.lua").instrs(arg[1])

local f = assert(io.open(arg[1], "rb"))
local data = f:read("a"); f:close()
assert(data:sub(1, 6) == "\127ELF\2\1", "not a little-endian ELF64 file")

local function put (off, fmt, ...)
  local s = string.pack(fmt, ...)
  data = data:sub(1, off) .. s .. data:sub(off + #s + 1)
end

local shoff = string.unpack("<I8", data, 41)
local shnum, shstrndx = string.unpack("<I2I2", data, 61)
local secs = {}
for i = 0, shnum - 1 do
  local name, type, _, _, offset, size, _, info =
    string.unpack("<I4I4I8I8I8I8I4I4", data, shoff + i * 64 + 1)
  secs[i] = { name = name, type = type, offset = offset, size = size, info = info }
end

local names = secs[shstrndx]
for i = 0, shnum - 1 do
  local s = secs[i]
  local name = string.unpack("z", data, names.offset + s.name + 1)
  if name:match("^%.text%$") then
    put(names.offset + s.name, "c6", ".text.")
    local l = instrs(name)
    s.instrs = l
    while l[#l].mn:match("nop") do
      s.size = l[#l].off; l[#l] = nil
    end
    put(shoff + i * 64 + 32, "<I8", s.size)
  end
end

-- is the 32-bit field at 'off' of section 's' sign-extended?
local function signed (s, off)
  local l, k = s.instrs, 1
  while l[k + 1] and l[k + 1].off <= off do k = k + 1 end
  local last = off + 4 == (l[k + 1] and l[k + 1].off or s.size)
  return not (last and l[k].mn:find("$", 1, true)) or  -- a displacement
         data:byte(s.offset + l[k].off + 1) & 0xf8 == 0x48  -- REX.W
end

for i = 0, shnum - 1 do
  local s = secs[i]
  if s.type == 2 then  -- SHT_SYMTAB
    for at = s.offset, s.offset + s.size - 1, 24 do
      local info, _, sec = string.unpack("<BBI2", data, at + 5)
      if info & 15 == 2 and sec ~= 0 then put(at + 16, "<I8", secs[sec].size) end
    end
  elseif s.type == 4 then  -- SHT_RELA
    for at = s.offset, s.offset + s.size - 1, 24 do
      local off, kind, sym, add = string.unpack("<I8I4I4i8", data, at + 1)
      local field = secs[s.info].offset + off
      local fmt = kind == 1 and "<i8" or "<i4"
      add = add + string.unpack(fmt, data, field + 1)
      put(field, fmt, 0)
      if kind == 2 then add = add - 4
      elseif kind == 10 then
        if signed(secs[s.info], off) then kind = 11 end
      else assert(kind == 1, "unknown relocation")
      end
      put(at, "<I8I4I4i8", off, kind, sym, add)
    end
  end
end

f = assert(io.open(arg[1], "wb"))
f:write(data); f:close()
