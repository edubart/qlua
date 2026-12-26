--[[
** $Id: ljitgen_calls.lua $
** Copy-and-patch JIT: which stencils of regions call functions, and what that
** does to the registers that calls destroy (ljit_t2regs.h): the scratch I5, and
** I7 where the machine has it
** See Copyright Notice in lua.h
--]]

-- The names of all stencils of ljit_s_t2.c and ljit_s_tm.c that call, up to a
-- number of a register, and what follows from the call:
--   "keeps"    nothing: I7 is kept (T2_KEEP), I5 not used any more
--   "gives"    so, but I5 has the result, or its old value again
--   "leaves"   I7 is lost: the code goes on without the region's registers
local calls = {
  t2_fcall1 = "keeps", t2_fcall2 = "keeps", t2_fcallm = "keeps",
  t2_fcallp = "keeps", t2_fmodp = "keeps", t2_vcall2 = "keeps",
  t2_vcallf = "keeps", t2_vcallm = "keeps", tm_grow = "keeps",
  tm_vbaru = "keeps", tm_vfast = "keeps", tm_vgetw = "keeps",
  tm_vset = "keeps", tm_vsets = "keeps", tm_vsetv = "keeps",
  tm_vsetw = "keeps", tm_vstreq = "keeps", tm_vstrtab = "keeps",
  tm_lid = "gives", tm_newt = "gives", tm_vlen = "gives", tm_vnextk = "gives",
  tm_vanyeq = "gives",
  tm_vstrfn = "gives", tm_vsub = "gives",
  t2_probe = "leaves", tr_deopt = "leaves", tr_gcstep = "leaves",
  tr_moreroom = "leaves", tr_pushpc = "leaves", tr_real = "leaves",
}

-- What is wrong with the stencil 'name', or nil.  'ins' lists its instructions
-- ({ off =, mn = }); 'm' has patterns for the texts of the machine's
-- instructions: 'scratch' (I5 is used), 'call', and with I7 'back' (I7 is
-- written) and 'jmp' (which captures the target).  'cold' has the offsets of
-- calls that do not return
local function check (name, ins, m, cold)
  local after = calls[name:match("^t%w_%a+%d?%f[_\0]")]
  local called, lost, back = false, false, {}
  for _, i in ipairs(ins) do
    if m.back and i.mn:find(m.back) then back[i.off] = true end
  end
  for _, i in ipairs(ins) do
    if i.mn:find(m.scratch) then
      -- (one that has 5 for a float shares its source with others that have not)
      if not name:find("_5") then return "uses the scratch register" end
      if called and after ~= "gives" then return "uses the scratch register after a call" end
    elseif i.mn:find(m.call) and not cold[i.off] then
      if not after then return "makes a call (see ljitgen_calls.lua)" end
      if lost then break end
      called, lost = true, m.back and after ~= "leaves"
    elseif back[i.off] or
           m.jmp and back[tonumber(i.mn:match(m.jmp) or "", 16)] then lost = false end
  end
  if lost then return "loses I7 in a call (T2_KEEP)" end
end

return check
