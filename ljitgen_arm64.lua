--[[
** $Id: ljitgen_arm64.lua $
** Copy-and-patch JIT: what the stencil extractor (ljitgen.lua) knows
** about arm64 (the interface is described in ljitgen_x86_64.lua)
** See Copyright Notice in lua.h
--]]

local M = { machine = 183 }

M.reltypes = {
  [264] = "G0",       -- R_AARCH64_MOVW_UABS_G0_NC
  [265] = "G1U",      -- R_AARCH64_MOVW_UABS_G1
  [266] = "G1",       -- R_AARCH64_MOVW_UABS_G1_NC
  [267] = "G2U",      -- R_AARCH64_MOVW_UABS_G2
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
    if kind ~= "G0" and kind ~= "G1" and kind ~= "G2U" then return "use JIT_U64" end
  elseif kind == "G1" or kind == "G2U" then return "not 64 bits"
  elseif cls == "s32" and kind == "G1U" then return "use JIT_S32"
  end
end


function M.badcode (code)
  local i = string.unpack("<I4", code)
  if i & 0xffffff3f == 0xd503241f or i == 0xd503233f then
    return "starts with bti or paciasp (use -mbranch-protection=none)"
  end
end


function M.tail (code, n, r)
  return r.offset == n - 4 and r.kind == "JUMP26" and
         string.unpack("<I4", code, n - 3) == 0x14000000
end


return M
