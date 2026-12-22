-- a53scan.lua DIR: places of Cortex-A53 erratum 843419 (adrp in the last 8 bytes of a
-- 4 KB page, a load or store, a load or store through its register) and 835769
-- (load or store, multiply-add) in the tier-1 code of LUA_JIT_DUMP=DIR
local n, f843, f835, fn843, adrps = 0, 0, 0, 0, 0
local function ldst(i) return i & 0x0a000000 == 0x08000000 end       -- load/store class
local function pairload(i) return i & 0x3a400000 == 0x28400000 end   -- ldp
local function uimm(i) return i & 0x3b000000 == 0x39000000 end
local function branch(i) return i & 0x1c000000 == 0x14000000 end
for name in io.popen("ls " .. arg[1] .. "/*.txt"):lines() do
  if not name:find("regions") then
    local base
    for l in io.lines(name) do base = l:match("code 0x(%x+) size"); if base then break end end
    base = tonumber(base, 16)
    local h = io.open(name:gsub("txt$", "bin"), "rb"); local s = h:read("a"); h:close()
    local w, hit = {}, false
    for o = 1, #s - 3, 4 do w[#w+1] = string.unpack("<I4", s, o) end
    n = n + #w
    for k, i in ipairs(w) do
      if i & 0x9f000000 == 0x90000000 then
        adrps = adrps + 1
        local pc, rd = (base + 4*(k-1)) & 0xfff, i & 31
        if pc >= 0xff8 and w[k+2] and ldst(w[k+1]) and not pairload(w[k+1]) then
          local a, b = w[k+2], w[k+3]
          local function bad(x) return x and uimm(x) and (x >> 5) & 31 == rd end
          if bad(a) or (not branch(a) and bad(b)) then f843 = f843 + 1; hit = true
            if f843 <= 3 then print(string.format("  %s +0x%x at %x: %08x %08x %08x %08x", name:match("[^/]*$"), 4*(k-1), base+4*(k-1), i, w[k+1], a, b)) end end
        end
      end
      if i & 0x9f000000 == 0x9b000000 and (i >> 10) & 31 ~= 31 and i & 0x00400000 == 0 and k > 1 and ldst(w[k-1]) then
        local p = w[k-1]; local rt, L = p & 31, (p >> 22) & 3 ~= 0
        local dep = L and (rt == (i >> 5) & 31 or rt == (i >> 16) & 31 or rt == (i >> 10) & 31)
        if not dep then f835 = f835 + 1; if f835 < 4 then print(string.format('  835769: %08x %08x', p, i)) end end end
    end
    if hit then fn843 = fn843 + 1 end
  end
end
print(n .. " instructions, " .. adrps .. " adrp; 843419: " .. f843 .. " places in " .. fn843 .. " functions; 835769 pairs: " .. f835)
