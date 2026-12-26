--[[
** $Id: ljitgen_arm64.lua $
** Copy-and-patch JIT: what the stencil extractor (ljitgen.lua) knows
** about arm64 (the interface is described in ljitgen_x86_64.lua)
** See Copyright Notice in lua.h
--]]

local M = { machine = 183 }

M.regions = { scratch = "%f[%w][xw]15%f[%W]", call = "^blr?%s" }  -- (testes-jit/scratchcheck.lua)

M.reltypes = {
  [264] = "G0",       -- R_AARCH64_MOVW_UABS_G0_NC
  [265] = "G1U",      -- R_AARCH64_MOVW_UABS_G1
  [266] = "G1",       -- R_AARCH64_MOVW_UABS_G1_NC
  [267] = "G2U",      -- R_AARCH64_MOVW_UABS_G2
  [268] = "G2",       -- R_AARCH64_MOVW_UABS_G2_NC
  [269] = "G3",       -- R_AARCH64_MOVW_UABS_G3
  [271] = "G1S",      -- R_AARCH64_MOVW_SABS_G1
  [275] = "ADRP",     -- R_AARCH64_ADR_PREL_PG_HI21
  [277] = "LO12_0",   -- R_AARCH64_ADD_ABS_LO12_NC
  [278] = "LO12_0",   -- R_AARCH64_LDST8_ABS_LO12_NC
  [282] = "JUMP26",   -- R_AARCH64_JUMP26
  [283] = "JUMP26",   -- R_AARCH64_CALL26
  [284] = "LO12_1",   -- R_AARCH64_LDST16_ABS_LO12_NC
  [285] = "LO12_2",   -- R_AARCH64_LDST32_ABS_LO12_NC
  [286] = "LO12_3",   -- R_AARCH64_LDST64_ABS_LO12_NC
}


function M.check (cls, kind, addend)
  local pcrel = kind == "ADRP" or kind:match("^LO12") ~= nil
  if cls == "code" then
    if kind ~= "JUMP26" and not pcrel then return "bad code reference" end
  elseif cls == "data" or cls == "rodata" then
    if not pcrel then return "only PC-relative (use JIT_DADDR)" end
  elseif cls == "func" then
    -- (its address is not within reach of adrp)
    if pcrel then return "only calls, or JIT_FNADDR" end
    if addend ~= 0 then return "bad addend" end
  elseif kind == "ADRP" or kind == "JUMP26" then
    return "value used PC-relatively"
  elseif addend ~= 0 then return "bad addend"
  elseif cls == "u64" then
    if not kind:match("^G") or kind == "G1U" or kind == "G1S" then return "use JIT_U64" end
  elseif kind == "G1" or kind:match("^G[23]") then return "not 64 bits"
  elseif cls == "s32" and kind == "G1U" then return "use JIT_S32"
  end
end


function M.badcode (code)
  local i = string.unpack("<I4", code)
  if i & 0xffffff3f == 0xd503241f or i == 0xd503233f then
    return "starts with bti or paciasp (use -mbranch-protection=none)"
  end
  -- Cortex-A53 erratum 843419: 'adrp xN' at the end of a 4 KB page, a load or
  -- store, and one with an offset from xN (maybe after another instruction)
  -- can use a wrong address.  Linkers repair it; here no code may have it
  for at in code:gmatch("()....") do
    local i, a, b, c = string.unpack("<I4I4I4I4", code .. ("\0"):rep(12), at)
    local function off (i) return i & 0x3b0003e0 == 0x39000000 | (code:byte(at) & 31) << 5 end
    if i & 0x9f000000 == 0x90000000 and a & 0x0a000000 == 0x08000000 and
       (off(b) or off(c)) then
      return "has the sequence of Cortex-A53 erratum 843419 (use JIT_DATA or JIT_DADDR)"
    end
  end
end


function M.tail (code, n, r)
  return r.offset == n - 4 and r.kind == "JUMP26" and
         string.unpack("<I4", code, n - 3) == 0x14000000
end


-- every instruction has 4 bytes (GCC puts no data into the code)
function M.instrs ()
  return function (_, code)
    local l = {}
    for off = 0, #code - 4, 4 do l[#l + 1] = { off = off } end
    return l
  end
end


local CBR <const>, TBR <const> = 0x7ffff << 5, 0x3fff << 5  -- offset fields

function M.classify (ins, code)
  local s = ins.s
  local i = string.unpack("<I4", code, s + 1)
  local r = ins.rel[1]
  if #ins.rel > 1 or (r and r.offset ~= s) then return false end
  local function offset (at, n)  -- signed field of 'n' bits, in bytes
    local v = (i >> at) & ((1 << n) - 1)
    return ((v ~ (1 << (n - 1))) - (1 << (n - 1))) * 4
  end
  if i & 0xfc000000 == 0x14000000 then  -- b
    if not r then ins.br, ins.dst = "jmp", s + offset(0, 26)
    elseif r.target == "HOLE" and r.addend == 0 then
      ins.br, ins.hole, ins.term = "jmp", r, true
    elseif r.target == "HELPER" then ins.term, ins.tail = true, true
    else return false
    end
  elseif i & 0xfc000000 == 0x94000000 then  -- bl
    if not r then return false end
    ins.call = true
  elseif i & 0xff000010 == 0x54000000 and i & 15 < 14 or  -- b.<cond>
         i & 0x7e000000 == 0x34000000 then  -- cbz, cbnz
    if r then return false end
    ins.br, ins.op, ins.dst = "jcc", i & ~CBR, s + offset(5, 19)
  elseif i & 0x7e000000 == 0x36000000 then  -- tbz, tbnz
    if r then return false end
    ins.br, ins.op, ins.dst = "jcc", i & ~TBR, s + offset(5, 14)
  elseif i & 0xfffffc1f == 0xd61f0000 then ins.term = true  -- br
  elseif i & 0xfffffc1f == 0xd63f0000 then ins.call = true  -- blr
  elseif i == 0xd65f03c0 then ins.slow, ins.term = true, true
  elseif i & 0xffe0001f == 0xd4200000 then ins.term = true  -- brk
  elseif i & 0x1c000000 == 0x14000000 and i & 0xff000000 ~= 0xd5000000 then
    return false  -- another branch or exception (msr, mrs, hints pass)
  elseif not r and (i & 0x1f000000 == 0x10000000 or  -- adr, adrp
                    i & 0x3b000000 == 0x18000000) then  -- ldr (literal)
    return false  -- a local label: stale once moved
  end
  ins.slow = ins.slow or ins.call or
             i & 0xff8003ff == 0xd10003ff or  -- sub sp, sp, #n
             i & 0xffc003e0 == 0xa98003e0 or  -- stp x, x, [sp, #n]!
             i & 0xffe00fe0 == 0xf8000fe0     -- str x, [sp, #n]!
  return true
end


local function isbit (ins) return ins.op & 0x7e000000 == 0x36000000 end

function M.invert (ins)
  ins.op = ins.op ~ (ins.op >> 24 == 0x54 and 1 or 1 << 24)
end


-- cbz and b.<cond> reach 1 MB (a function with more code does not get
-- patched and stays in the interpreter), tbz only 32 KB: its long form is the
-- inverted test and a 'b'.  So are cold branches to holes: that of 'entry' goes to
-- a region, which may be anywhere ('luaJ_t2_relink')
local function withb (ins) return isbit(ins) or (ins.hole and ins.cold) end

function M.size (ins, long)
  return (long and ins.br == "jcc" and withb(ins)) and 8 or 4
end


function M.fits (ins, d)
  return ins.br == "jmp" or not isbit(ins) or (-0x8000 <= d and d < 0x8000)
end


function M.encode (ins, long, d)
  local function b (d) return 0x14000000 | (d >> 2) & 0x3ffffff end
  if ins.br == "jmp" then
    if d then return string.pack("<I4", b(d)) end
    return string.pack("<I4", b(0)), 0, "JUMP26", 0
  elseif not withb(ins) then
    if d then return string.pack("<I4", ins.op | (d >> 2 << 5) & CBR) end
    return string.pack("<I4", ins.op), 0, "BCOND19", 0
  elseif not long then
    return string.pack("<I4", ins.op | (d >> 2 << 5) & TBR)
  end
  local skip = ins.op ~ (ins.op >> 24 == 0x54 and 1 or 1 << 24) | 2 << 5  -- (over the 'b')
  if d then return string.pack("<I4I4", skip, b(d - 4)) end
  return string.pack("<I4I4", skip, b(0)), 4, "JUMP26", 0
end


return M
