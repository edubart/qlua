-- testes-jit/scratchcheck.lua ARCH OBJDUMP OBJ.o ... -- checks stencils of regions
-- by ljitgen_calls.lua, as ljitgen does on x86-64 at every build
local dir = arg[0]:match("^(.-)[^/]*$") .. "../"
local m = dofile(dir .. "ljitgen_" .. arg[1] .. ".lua").regions
local check = dofile(dir .. "ljitgen_calls.lua")
local n, nbad, used = 0, 0, 0
for i = 3, #arg do
  local name, ins
  local function done ()
    local why = name and check(name, ins, m, {})
    if why then print("scratchcheck: " .. name .. " " .. why); nbad = nbad + 1 end
  end
  local p = assert(io.popen(arg[2] .. ' -d -w --no-show-raw-insn "' .. arg[i] .. '"'))
  for line in p:lines() do
    local new = line:match("^%x+ <jit_st_(.*)>:$")
    local off, mn = line:match("^%s*(%x+):%s*(.*)$")
    if new then done(); name, ins, n = new, {}, n + 1
    elseif off and name then
      ins[#ins + 1] = { off = tonumber(off, 16), mn = mn }
      if mn:find(m.scratch) then used = used + 1 end
    end
  end
  done()
  p:close()
end
print(string.format("scratchcheck: %d stencils, %d uses, %d errors", n, used, nbad))
os.exit(nbad == 0 and used > 0)
