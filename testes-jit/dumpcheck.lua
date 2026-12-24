--[[
** testes-jit/dumpcheck.lua -- checks the final machine code of compiled
** functions dumped with LUA_JIT_DUMP=dir (ljit.c 'dumpcode')
**
** usage: lua dumpcheck.lua [-MACHINE] DIR      (-arm64, -riscv64; else x86-64)
**
** For every dumped function: decodes its code (x86-64: with objdump, binary
** mode) and checks, mechanically:
**  * every item's main part and cold part starts at an instruction
**    boundary, and the code ends at one (nothing straddles an item);
**  * the main parts of the items are contiguous and nothing lies outside
**    the items, except int3 padding between the main parts and the cold
**    parts (aligned to CODE_ALIGN in ljit.c);
**  * every direct jump or call lands either inside the item it belongs
**    to (its main or cold part, or the address right after its main part
**    when its final jump was stripped), at the start of an item (a code
**    hole), on a helper or on a veneer of the arena's first page; never
**    in the middle of an instruction;
**  * every RIP-relative operand (arm64: adrp, its page; riscv64: auipc)
**    points into the function's data block, its own code, the arena's first
**    page (rodata) or a helper/core symbol.
--]]

local ARM, RV = arg[1] == "-arm64", arg[1] == "-riscv64"
local dir = arg[2] or arg[1]
if not dir then io.stderr:write("usage: lua dumpcheck.lua [-MACHINE] DIR\n"); os.exit(2) end

local nerr, nfun, nins, nbr = 0, 0, 0, 0
local function err (fn, fmt, ...)
  nerr = nerr + 1
  if nerr <= 50 then io.stderr:write("dumpcheck: ", fn, ": ", string.format(fmt, ...), "\n") end
end

local function s8 (b) return b >= 128 and b - 256 or b end

local p = io.popen("ls '" .. dir .. "'")
local files = {}
for l in p:lines() do local b = l:match("^(.*)%.txt$"); if b then files[#files + 1] = b end end
p:close()
table.sort(files)

for _, base in ipairs(files) do
  local fn = base
  local tf = io.open(dir .. "/" .. base .. ".txt"); local txt = tf:read("a"); tf:close()
  txt = txt:gsub("\r\n", "\n"):gsub(" (%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x)%f[%X]", " 0x%1")  -- (Windows)
  local bf = io.open(dir .. "/" .. base .. ".bin", "rb")
  if not bf then goto continue end
  local code = bf:read("a"); bf:close()
  nfun = nfun + 1
  do
    local src, caddr, daddr, dsz, arena, page =
      txt:match("^(.-) code 0x(%x+) size %d+ data 0x(%x+) size (%d+) arena 0x(%x+) page (%d+)\n")
    if not caddr then err(fn, "bad header"); goto continue end
    fn = base .. " (" .. src .. ")"
    caddr, daddr, arena = tonumber(caddr, 16), tonumber(daddr, 16), tonumber(arena, 16)
    dsz, page = tonumber(dsz), tonumber(page)
    local cend = caddr + #code
    local helpers = {}
    for h, real in txt:gmatch("\nhelper 0x(%x+) 0x(%x+)") do
      helpers[tonumber(h, 16)] = true; helpers[tonumber(real, 16)] = true
    end
    local items = {}
    for line in txt:gmatch("[^\n]+") do
      local off, size, coff, csize, rest = line:match("^%s*(%x+)%s+(%d+) cold%s+(%x+)%s+(%d+)  (.*)$")
      if off then
        items[#items + 1] = { off = tonumber(off, 16), size = tonumber(size),
                              coff = tonumber(coff, 16), csize = tonumber(csize), what = rest }
      end
    end
    -- decode
    local bin = dir .. "/" .. base .. ".bin"
    local pp = not (ARM or RV) and io.popen(string.format("objdump -D -b binary -m i386:x86-64 -w --no-show-raw-insn "
                                      .. "--adjust-vma=0x%x '%s' 2>/dev/null", caddr, bin))
    local I, at = {}, {}
    if ARM or RV then
      local o = 0
      while o < #code do
        local w = string.unpack("<I4", code, o + 1)
        I[#I + 1] = { a = caddr + o, mn = "", w = w }
        at[o] = I[#I]
        o = o + (RV and w & 0x7f == 0x17 and 8 or 4)  -- (auipc: a pair)
      end
    else for line in pp:lines() do
      local a, mn = line:match("^%s*(%x+):\t(.*)$")
      if a then
        local x = { a = tonumber(a, 16), mn = mn }
        I[#I + 1] = x; at[x.a - caddr] = x
      end
    end
    pp:close() end
    for k, x in ipairs(I) do x.len = (I[k + 1] and I[k + 1].a or cend) - x.a end
    nins = nins + #I
    -- owner item of every byte; boundaries
    local owner = {}
    local starts = {}
    for idx, it in ipairs(items) do
      if it.size > 0 then
        starts[it.off] = true
        if not at[it.off] then err(fn, "item %d (%s) main part at %x is not an instruction boundary", idx, it.what, it.off) end
        for o = it.off, it.off + it.size - 1 do
          if owner[o] then err(fn, "items %d and %d overlap at %x", owner[o], idx, o); break end
          owner[o] = idx
        end
      else
        starts[it.off] = true
      end
      if it.csize > 0 then
        if not at[it.coff] then err(fn, "item %d (%s) cold part at %x is not an instruction boundary", idx, it.what, it.coff) end
        for o = it.coff, it.coff + it.csize - 1 do
          if owner[o] then err(fn, "items %d and %d overlap at %x", owner[o], idx, o); break end
          owner[o] = idx
        end
      end
    end
    -- consecutive main parts are contiguous
    local prevend = 0
    for idx, it in ipairs(items) do
      if it.off > prevend then
        err(fn, "bytes %x..%x before item %d belong to no item", prevend, it.off, idx)
      elseif it.off < prevend then
        err(fn, "item %d at %x overlaps the previous one (ends %x)", idx, it.off, prevend)
      end
      prevend = it.off + it.size
    end
    -- the only bytes outside the items: int3 padding between the end of
    -- the main parts and the first cold part (aligned, ljit.c CODE_ALIGN);
    -- no branch may land there (checked below: not an item start)
    local coldstart = math.huge
    for _, it in ipairs(items) do
      if it.csize > 0 and it.coff < coldstart then coldstart = it.coff end
    end
    for o = 0, #code - 1 do
      if not owner[o] and not (o >= prevend and o < coldstart and code:byte(o + 1) == ((ARM or RV) and 0 or 0xcc)) then
        err(fn, "byte %x belongs to no item", o); break
      end
    end
    -- branches and RIP-relative operands
    for _, x in ipairs(I) do
      local o = x.a - caddr
      local b0, b1 = code:byte(o + 1), code:byte(o + 2)
      local tgt, page_
      if ARM then
        local w = x.w
        local function rel (at, n)  -- signed field of 'n' bits
          local v = w >> at & (1 << n) - 1
          return v >= 1 << n - 1 and v - (1 << n) or v
        end
        if w >> 26 & 31 == 5 then tgt = x.a + 4 * rel(0, 26)  -- b, bl
        elseif w >> 24 == 0x54 or w >> 25 & 63 == 26 then tgt = x.a + 4 * rel(5, 19)
        elseif w >> 25 & 63 == 27 then tgt = x.a + 4 * rel(5, 14)  -- tbz
        elseif w >> 24 & 0x9f == 0x90 then  -- adrp
          page_ = ((x.a >> 12) + (rel(5, 19) << 2 | w >> 29 & 3)) << 12
        elseif w >> 24 & 0x9f == 0x10 or w >> 24 & 0x3b == 0x18 then
          err(fn, "unexpected adr or literal at %x", o)
        end
      elseif RV then
        local w, op = x.w, x.w & 0x7f
        local function sx (v, n) return v - ((v >> n - 1) << n) end
        if op == 0x17 then
          local w2 = string.unpack("<I4", code, o + 5)
          local lo = w2 & 0x7f == 0x23 or w2 & 0x7f == 0x27  -- a store
          lo = sx(lo and w2 >> 20 & 0xfe0 | w2 >> 7 & 31 or w2 >> 20, 12)
          local t = x.a + sx(w & 0xfffff000, 32) + lo
          if w2 >> 15 & 31 ~= w >> 7 & 31 then err(fn, "'auipc' alone at %x", o)
          elseif w2 & 0x7f == 0x67 then tgt = t
          elseif not (t >= daddr and t < daddr + dsz or t >= caddr and t < cend or
                      t >= arena and t < arena + page) then
            err(fn, "PC-relative operand at %x points to %x", o, t)
          end
        elseif op == 0x6f then
          tgt = x.a + sx(w >> 20 & 0x7fe | w >> 9 & 0x800 | w & 0xff000 | w >> 11 & 0x100000, 21)
        elseif op == 0x63 then
          tgt = x.a + sx(w >> 7 & 0x1e | w >> 20 & 0x7e0 | (w & 0x80) << 4 | w >> 19 & 0x1000, 13)
        end
      elseif b0 == 0xe8 and x.len == 5 or b0 == 0xe9 and x.len == 5 then
        tgt = x.a + 5 + string.unpack("<i4", code, o + 2)
      elseif b0 == 0xeb and x.len == 2 or (b0 >= 0x70 and b0 <= 0x7f and x.len == 2) then
        tgt = x.a + 2 + s8(b1)
      elseif b0 == 0x0f and b1 >= 0x80 and b1 <= 0x8f and x.len == 6 then
        tgt = x.a + 6 + string.unpack("<i4", code, o + 3)
      elseif x.mn:match("^j") and not x.mn:match("%*") or x.mn:match("^loop") then
        err(fn, "unexpected branch form at %x: %s", o, x.mn)
      elseif x.mn:match("^call") and not x.mn:match("%*") then
        err(fn, "unexpected call form at %x: %s", o, x.mn)
      end
      local me = owner[o]
      if tgt then
        nbr = nbr + 1
        local t = tgt - caddr
        if tgt >= caddr and tgt < cend then
          local it = items[me] or { off = -1, size = 0, coff = -1, csize = 0 }
          local inown = (t >= it.off and t < it.off + it.size) or
                        (t >= it.coff and t < it.coff + it.csize) or
                        t == it.off + it.size  -- stripped tail
          if not at[t] then
            err(fn, "branch at %x lands inside an instruction (%x)", o, t)
          elseif not inown and not starts[t] then
            err(fn, "branch at %x (item %s) lands at %x, neither its own code nor an item start",
                o, tostring(me), t)
          end
        elseif tgt == cend and items[me] and t == items[me].off + items[me].size then
          -- (cannot happen: main parts are followed by cold parts)
          err(fn, "branch at %x to the end of the code", o)
        elseif not helpers[tgt] and not (tgt >= arena and tgt < arena + page) then
          err(fn, "branch at %x leaves the function to %x (not a helper or veneer)", o, tgt)
        end
      end
      local rip = x.mn:match("%(%%rip%)") and x.mn:match("# 0x(%x+)")
      if page_ then
        local function hit (lo, n) return page_ < lo + n and page_ + 4096 > lo end
        if not (hit(daddr, dsz) or hit(caddr, #code) or hit(arena, page)) then
          err(fn, "adrp at %x points to page %x", o, page_)
        end
      end
      if rip then
        local r = tonumber(rip, 16)
        if not ((r >= daddr and r < daddr + dsz) or (r >= caddr and r < cend) or
                (r >= arena and r < arena + page) or helpers[r]) then
          -- core data symbol (e.g. a luaX_ table): allow only near a helper
          local near = false
          for h in pairs(helpers) do if math.abs(h - r) < (64 << 20) then near = true; break end end
          if not near then err(fn, "RIP-relative operand at %x points to %x", o, r) end
        end
      end
    end
  end
  ::continue::
end

if nfun == 0 then err(dir, "no functions") end
io.stderr:write(string.format("dumpcheck: %d functions, %d instructions, %d direct branches, %d errors\n",
                              nfun, nins, nbr, nerr))
os.exit(nerr == 0 and 0 or 1, true)
