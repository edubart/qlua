--[[
** $Id: ljitgen_x86_64.lua $
** Copy-and-patch JIT: what the stencil extractor (ljitgen.lua) knows
** about x86-64
** See Copyright Notice in lua.h
**
** A backend returns a table (runtime side: ljit_x86_64.h):
**   machine   ELF machine number ('ljitgen_<name>.lua' is loaded for it,
**             see MACHINES in ljitgen.lua)
**   reltypes  ELF relocation type -> name of the generic kind (JIT_R_*)
**   relocs(list)  (optional) the relocations of a stencil, or nil and what
**             is wrong: a chance to make each one stand for itself
**   check(cls, kind, addend)  may relocation 'kind' refer to an object of
**             class 'cls' (a hole class, 'rodata' or 'func')?  Returns
**             what is wrong, or nil
**   badcode(code)  what is wrong with a stencil's final code, or nil
**   tail(code, n, r)  is relocation 'r' that of a jump that ends the first
**             'n' bytes of 'code' (JIT_ARCH_JUMPSIZE bytes, strippable)?
** and, to lay stencils out again (without 'instrs' they stay as GCC made
** them):
**   instrs(path)  a function (section name, code) that lists the
**             instructions of a section, { off =, mn = }
**   classify(ins, code)  describe the instruction 'ins' (s: offset, len,
**             rel: its relocations, mn); false if it is unknown.  Sets:
**      br     "jmp" or "jcc" (any conditional branch), with
**      dst    its target, an offset in 'code', or
**      hole   its relocation, to a code hole
**      term   control never goes to the next instruction
**      tail   jump to a helper (copied as it is)
**      call   a call
**      slow   part of a slow path (calls, stack frames, returns)
**   invert(ins)  invert the condition of a "jcc"
**   size(ins, long)  size of branch 'ins' in its short or long form
**             (branches to holes and between parts are long)
**   fits(ins, d)  does the short form reach 'd' bytes from its start?
**   encode(ins, long, d)  code of branch 'ins' to 'd' bytes from its
**             start; when 'd' is nil also the offset, kind and addend of
**             the relocation that sets its target
--]]

local M = { machine = 62 }

M.reltypes = {
  [1] = "ABS64",    -- R_X86_64_64
  [2] = "PC32",     -- R_X86_64_PC32
  [4] = "PC32",     -- R_X86_64_PLT32 (no PLT: patched as PC32)
  [10] = "ABS32",   -- R_X86_64_32
  [11] = "ABS32S",  -- R_X86_64_32S
  [14] = "ABS8",    -- R_X86_64_8
}


function M.check (cls, kind, addend)
  if cls == "code" then
    if kind ~= "PC32" and kind ~= "ABS64" then return "bad code reference" end
  elseif cls == "data" then
    if kind ~= "PC32" then return "only RIP-relative (use JIT_DADDR)" end
  elseif cls == "rodata" then
    if kind ~= "PC32" then return "absolute" end
  elseif cls == "func" then
    if kind ~= "PC32" then return "only rel32 calls or RIP-relative access" end
  elseif kind == "PC32" then return "value used PC-relatively"
  elseif cls == "u64" then
    if kind ~= "ABS64" then return "use JIT_U64" end
  elseif cls == "s32" then
    if kind ~= "ABS32S" then return "use JIT_S32" end
  elseif cls == "u32" then
    if kind == "ABS64" then return "not 64 bits" end
    if kind == "ABS32" and addend < 0 then
      return "negative addend in zero-extending reloc (use JIT_S32)"
    end
  end
end


function M.badcode (code)
  if code:sub(1, 4) == "\xf3\x0f\x1e\xfa" then
    return "starts with endbr64 (use -fcf-protection=none)"
  end
end


function M.tail (code, n, r)
  return r.offset == n - 4 and r.kind == "PC32" and r.addend == -4 and
         code:byte(n - 4) == 0xe9
end


-- What tier 2 relies on (ISCR, ljit_r_tr.c; 'ckitem', ljit_r_trck.h): a stencil
-- uses the scratch register 'reg' as I5 only, so its name says 5 for an integer
-- (t2_fop_add_5_3 has F5); and only the stencils named here call a function,
-- which destroys it: they do not use it from there on, but for tm_newt and
-- tm_len, tm_vlen and tm_vnextk, which put their result there, and tm_lid_5, which gives it back.
-- They keep I7 (T2_KEEP, ljit_t2regs.h), but for those that leave the region or
-- have all registers in their slots.  (Failed assertions do not return)
local callers = { "^t2_fcall[12mp]_", "^t2_fmodp_", "^t2_vcall[2mf]_5_", "^tm_LEN$", "^tm_len_5_", "^tm_newt_5_", "^tm_sub_5_", "^tm_vfast_", "^tm_vstr", "^tm_vsub_", "^tm_CALL__", "^tm_CONCAT$", "^tm_L[TE]__",
                  "^tr_deopt$", "^t2_probe$", "^tr_real$", "^tr_gcstep$",
                  "^tr_moreroom$", "^tm_grow_", "^tm_vset_", "^tm_vset[svw]_", "^tm_vgetw_", "^tm_vnextk_5_", "^tm_vlen_", "^tr_pushpc$",
                  "^tm_lid_", "^tm_vbaru_" }
local function hasi5 (name)
  name = name:gsub("^t2_fcvt_%d", ""):gsub("^(tm_%a[gs]etf)_%d", "%1")
  if not name:find("_5") or name:find("^t2_[ls][dmt]f_") or
     name:find("^tm_[gs]etupf_") then return false end
  local op = name:match("^t2_(f%a+)")  -- floats, but for these
  return not op or op == "fcvtx" or op == "fcmpi" or op == "ftoi" or
         op == "ffloor" or op == "fceil" or op:find("^forloop")
end
function M.badscratch (ins, reg, name, relocs)
  local called, asserts, lost, back = false, {}, false, {}
  for _, r in ipairs(relocs) do
    if r.id == "JIT_HELPER_luaJ_h_assertfail" then asserts[r.offset] = true end
  end
  for _, i in ipairs(ins) do  -- where I7 is given back
    if i.mn:find(",%r9", 1, true) or i.mn:find("pop +%%r9") then back[i.off] = true end
  end
  for _, i in ipairs(ins) do
    if i.mn:find("%" .. reg, 1, true) then
      if not hasi5(name) then return "uses the scratch register" end
      if called and not name:find("^tm_newt_5_") and not name:find("^tm_vnextk_5_") and not name:find("^tm_vs[tu][rb]") and not name:find("^tm_v?len_5_") and
         name ~= "tm_lid_5" then return "uses the scratch register after a call" end
    elseif (i.mn:find("^call") or i.mn:find("%scall")) and
           not asserts[i.off + 1] then
      if lost then break end
      local ok = false
      for _, p in ipairs(callers) do ok = ok or name:find(p) end
      called, lost = true, not (ok and (name:find("^tr_") or name == "t2_probe"))
      if not ok then return "makes a call (see 'callers', ljitgen_x86_64.lua)" end
    elseif back[i.off] or back[tonumber(i.mn:match("^jmp +0x(%x+)") or "", 16)] then lost = false end
  end
  if lost then return "loses I7 in a call (T2_KEEP)" end
end


-- instruction boundaries (objdump -d, at build time)
function M.instrs (path)
  -- (of a copy without symbols: objdump would search all for every section)
  local cmd = 'strip -s -o "@.d" "@" && ' ..
              'objdump -d -w --no-show-raw-insn "@.d"; rm -f "@.d"'
  local p = io.popen((cmd:gsub("@", (path:gsub("%%", "%%%%")))))
  if not p then return nil end
  local secs, cur = {}, nil
  for line in p:lines() do
    local sname = line:match("^Disassembly of section (%S+):$")
    if sname then cur = {}; secs[sname] = cur
    elseif cur then
      local off, mn = line:match("^%s*(%x+):%s*\t(.*)$")
      if off and mn:find("\t") then  -- LLVM's: as GNU's, 'jmpq\t*%rax'
        mn = mn:gsub("q?\t", " ", 1):gsub(", ", ",")
      end
      if off then cur[#cur + 1] = { off = tonumber(off, 16), mn = mn } end
    end
  end
  p:close()
  return function (sec) return secs[sec] end
end


local function s8 (b) return b >= 128 and b - 256 or b end

function M.classify (ins, code)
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
  local function helperrel (at)  -- tail jump to a helper
    local r = ins.rel[1]
    return #ins.rel == 1 and r.offset == s + at and
           r.target == "HELPER" and ins.len == at + 4
  end
  ins.call = bmn:match("^call")
  ins.slow = ins.call or bmn:match("^ret") or bmn:match("^push") or
             bmn:match("^sub%s+%S+,%%rsp$")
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
  elseif isj and not ins.call then
    return false  -- unknown branch shape
  end
  return true
end


function M.invert (ins) ins.cc = ins.cc ~ 1 end


function M.size (ins, long)
  if not long then return 2 end
  return ins.br == "jmp" and 5 or 6
end


function M.fits (ins, d) return -128 <= d - 2 and d - 2 <= 127 end


function M.encode (ins, long, d)
  if not long then
    return string.char(ins.br == "jmp" and 0xeb or 0x70 | ins.cc) ..
           string.pack("<i1", d - 2)
  end
  local op = ins.br == "jmp" and "\xe9" or string.char(0x0f, 0x80 | ins.cc)
  if d then return op .. string.pack("<i4", d - (#op + 4)) end
  return op .. "\0\0\0\0", #op, "PC32", -4
end


return M
