--[[
** $Id: ljitgen_riscv64.lua $
** Copy-and-patch JIT: what the stencil extractor (ljitgen.lua) knows
** about riscv64 (the interface is described in ljitgen_x86_64.lua)
** See Copyright Notice in lua.h
**
** Stencils have neither compressed instructions (-march=rv64g) nor linker
** relaxation (-mno-relax), and GCC writes an address as 'auipc' and the
** instruction that uses it, one after the other (-mno-explicit-relocs).
** Here such a pair is one instruction of 8 bytes.
--]]

local M = { machine = 243 }

M.regions = { scratch = "%f[%w]t6%f[%W]", call = "^jalr?%s+[^z%s]" }  -- (testes-jit/scratchcheck.lua)

M.reltypes = {
  [2] = "ABS64",     -- R_RISCV_64 (on the first instruction of 'jit_64')
  [18] = "JUMP",     -- R_RISCV_CALL (the same, from older assemblers)
  [19] = "JUMP",     -- R_RISCV_CALL_PLT
  [23] = "PCHI",     -- R_RISCV_PCREL_HI20
  [24] = "PCLO_I",   -- R_RISCV_PCREL_LO12_I
  [25] = "PCLO_S",   -- R_RISCV_PCREL_LO12_S
  [26] = "HI20",     -- R_RISCV_HI20
  [27] = "LO12",     -- R_RISCV_LO12_I
  [30] = "SLOT",     -- R_RISCV_TPREL_LO12_I (of 'jit_plus')
}


-- the relocation of the second instruction of a pair names the label of
-- the first one: give it the symbol of that one
function M.relocs (list)
  local hi, new = {}, {}
  for _, r in ipairs(list) do if r.type == 23 then hi[r.offset] = r end end
  for i, r in ipairs(list) do
    if r.type == 24 or r.type == 25 then
      local h = hi[r.sym.value]
      if not h or r.offset ~= h.offset + 4 or r.addend ~= 0 then
        return nil, string.format("no 'auipc' before +0x%x", r.offset)
      end
      r = { offset = r.offset, type = r.type, sym = h.sym, addend = h.addend }
    end
    new[i] = r
  end
  return new
end


function M.check (cls, kind, addend)
  local pcrel = kind:match("^PC") ~= nil
  if cls == "code" then
    if kind ~= "JUMP" and not pcrel then return "bad code reference" end
  elseif cls == "data" or cls == "rodata" then
    if not pcrel then return "only PC-relative (use JIT_DADDR)" end
  elseif addend ~= 0 then return "bad addend"
  elseif cls == "func" then
    if kind ~= "JUMP" and kind ~= "ABS64" then return "only calls, or JIT_FNADDR" end
  elseif cls == "u64" then
    if kind ~= "ABS64" then return "use JIT_U64" end
  elseif kind ~= "HI20" and kind ~= "LO12" and
         not (kind == "SLOT" and cls == "u32") then
    return "use JIT_U32 or JIT_S32"
  end
end


function M.badcode () end


local function word (code, at) return (string.unpack("<I4", code, at + 1)) end
local J <const>, NEAR <const> = "\x17\x03\0\0\x67\0\x03\0", "\x6f\0\0\0"  -- auipc t1, jr t1; j

function M.tail (code, n, r)
  return r.offset == n - 8 and r.kind == "JUMP" and code:sub(n - 7, n) == J
end


function M.instrs ()
  return function (_, code)
    local l, off = {}, 0
    while off < #code do
      l[#l + 1] = { off = off }
      off = off + (word(code, off) & 0x7f == 0x17 and 8 or 4)
    end
    return l
  end
end


local BIMM <const> = 0xfe000f80  -- offset field of branches

-- offsets of branches and of 'jal', out of and into the instruction
local function boffset (i)
  local v = i >> 7 & 0x1e | i >> 20 & 0x7e0 | (i & 0x80) << 4 | i >> 19 & 0x1000
  return v - (v & 0x1000) * 2
end
local function joffset (i)
  local v = i >> 20 & 0x7fe | i >> 9 & 0x800 | i & 0xff000 | i >> 11 & 0x100000
  return v - (v & 0x100000) * 2
end
local function branch (op, d)
  return string.pack("<I4", op | (d & 0x1e) << 7 | (d & 0x7e0) << 20 |
                            (d & 0x800) >> 4 | (d & 0x1000) << 19)
end
local function jal (d)
  return string.pack("<I4", 0x6f | (d & 0x7fe) << 20 | (d & 0x800) << 9 |
                            d & 0xff000 | (d & 0x100000) << 11)
end


function M.classify (ins, code)
  local s, r = ins.s, ins.rel[1]
  local i = word(code, s)
  local op, rd = i & 0x7f, i >> 7 & 31
  if op == 0x17 then  -- auipc and its other half
    if ins.len ~= 8 or not r or r.offset ~= s then return false end
    if r.kind == "JUMP" then
      if #ins.rel ~= 1 then return false end
      if rd == 1 then ins.call = true
      elseif code:sub(s + 1, s + 8) ~= J then return false
      elseif r.target == "HOLE" and r.addend == 0 then
        ins.br, ins.hole, ins.term = "jmp", r, true
      elseif r.target == "HELPER" then ins.term, ins.tail = true, true
      else return false
      end
    elseif #ins.rel ~= 2 or r.kind ~= "PCHI" then return false
    end
  elseif op == 0x63 then  -- beq, bne, blt, bge, bltu, bgeu
    if r then return false end
    ins.br, ins.op, ins.dst = "jcc", i & ~BIMM, s + boffset(i)
  elseif op == 0x6f then  -- jal
    if r or rd ~= 0 then return false end
    ins.br, ins.dst = "jmp", s + joffset(i)
  elseif op == 0x67 then  -- jalr
    if rd == 1 then ins.call = true
    elseif i == 0x8067 then ins.slow, ins.term = true, true
    elseif rd == 0 then ins.term = true
    else return false
    end
  elseif i == 0x100073 then ins.term = true  -- ebreak
  elseif i & 3 ~= 3 then return false  -- a compressed instruction
  end
  ins.slow = ins.slow or ins.call or
             i & 0x800fffff == 0x80010113  -- addi sp, sp, -n
  return true
end


function M.invert (ins) ins.op = ins.op ~ 0x1000 end


-- Branches reach 4 KB.  The long form is the inverted branch over a jump:
-- a 'jal' (1 MB) to the other part of the stencil, which clobbers nothing;
-- to a hole what GCC uses for it.  (A function with over 1 MB of code does
-- not get patched and stays in the interpreter)
function M.size (ins, long)
  local n = ins.hole and 8 or 4
  if ins.br == "jmp" then return n end
  return long and 4 + n or 4
end


function M.fits (ins, d)
  return ins.br == "jmp" or (-0x1000 <= d and d < 0x1000)
end


function M.encode (ins, long, d)
  local pre = ""
  if ins.br == "jcc" then
    if not long then return branch(ins.op, d) end
    pre = branch(ins.op ~ 0x1000, M.size(ins, true))
    d = d and d - 4
  end
  if d then return pre .. jal(d) end
  if ins.hole then return pre .. J, #pre, "JUMP", 0 end
  return pre .. NEAR, #pre, "JAL20", 0
end


return M
