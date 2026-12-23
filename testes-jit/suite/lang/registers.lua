-- Loops with many live numbers: written by a small generator with a fixed seed,
-- so that every operation of the region compiler meets most of its registers.
local L = dofile "../_lib.lua"
local rnd = L.random(20261223)
local function pick(t) return t[rnd(#t)] end
local fop, iop, cmp = {"+", "-", "*", "/"}, {"+", "-", "*", "&", "|", "~", "<<", ">>", "//", "%"}, {"<", "<=", ">", ">=", "==", "~="}
for prog = 1, 1300 do
  local nf, ni = rnd(8) - 1, rnd(7) - 1
  if nf + ni == 0 then ni = 2 end
  local F, I, code = {}, {"i"}, {}
  local src = {"local A, B, T, M = ...\n"}
  for k = 1, nf do F[k] = "f" .. k; src[#src + 1] = ("local f%d = %d.%d "):format(k, rnd(9), rnd(9)) end
  for k = 1, ni do I[k + 1] = "i" .. k; src[#src + 1] = ("local i%d = %d "):format(k, rnd(60)) end
  local kinds = {}
  local function add(n, f) for _ = 1, n do kinds[#kinds + 1] = f end end
  local function idx() return pick{pick(I) .. " % 8 + 1", "i % 8 + 1", tostring(rnd(8)), "i"} end
  if nf > 0 then
    local function fl() return pick(F) end
    add(6, function() return ("%s = %s %s %s"):format(fl(), fl(), pick(fop), rnd(4) == 1 and rnd(9) / 4 .. "" or fl()) end)
    add(1, function() return ("%s = %d.5 %s %s"):format(fl(), rnd(5), pick(fop), fl()) end)
    add(1, function() return ("%s = %s %s %s"):format(fl(), fl(), pick(fop), pick(I)) end)
    add(2, function() return ("%s = A[%s]"):format(fl(), idx()) end)
    add(2, function() return ("A[%s] = %s"):format(idx(), fl()) end)
    add(1, function() return ("%s = T.x%d"):format(fl(), rnd(3)) end)
    add(1, function() return ("T.x%d = %s"):format(rnd(3), fl()) end)
    add(1, function() return ("%s = M[%d][%s]"):format(fl(), rnd(2), idx()) end)
    add(1, function() return ("%s = math.%s(%s, %s)"):format(fl(), pick{"min", "max"}, fl(), fl()) end)
    add(1, function() return ("%s = math.%s(%s)"):format(fl(), pick{"abs", "sqrt", "sin", "cos"}, fl()) end)
    add(2, function() return ("if %s %s %s then %s = %s %s %s end"):format(fl(), pick(cmp), pick{fl(), "1.5", "2", pick(I)}, fl(), fl(), pick(fop), fl()) end)
    add(1, function() return ("%s = -%s"):format(fl(), fl()) end)
    add(1, function() return ("%s, %s = %s, %s"):format(F[1], F[#F], fl(), fl()) end)
  end
  if ni > 0 then
    local function it() return "i" .. rnd(ni) end
    add(5, function() return ("%s = %s %s %s"):format(it(), pick(I), pick(iop), rnd(3) == 1 and rnd(9) or pick(I)) end)
    add(1, function() return ("%s = B[%s]"):format(it(), idx()) end)
    add(1, function() return ("B[%s] = %s"):format(idx(), it()) end)
    add(1, function() return ("%s = T.n%d; T.n%d = %s"):format(it(), rnd(2), rnd(2), it()) end)
    add(1, function() return ("%s = math.%s(%s, %s)"):format(it(), pick{"min", "max"}, pick(I), pick(I)) end)
    add(2, function() return ("if %s %s %s then %s = %s %s %s end"):format(it(), pick(cmp), pick{it(), pick(I), rnd(50) .. ""}, it(), pick(I), pick(iop), pick(I)) end)
    add(1, function() return ("%s = %s"):format(it(), pick(I)) end)
    add(1, function() return ("for j = 1, %d do %s = %s + j %s 3 end"):format(rnd(4), it(), it(), pick{"*", "&", "~"}) end)
  end
  for k = 1, 4 + rnd(12) do code[k] = "  " .. pick(kinds)() end
  local all = {} for k = 1, nf do all[k] = F[k] end for k = 2, ni + 1 do all[#all + 1] = I[k] end
  src[#src + 1] = "\nfor i = 1, N do\n" .. table.concat(code, "\n") .. "\nend\nreturn " .. table.concat(all, ", ")
  local text = table.concat(src)
  local out = {}
  for _, n in ipairs{12, 30} do
    local A, B, T = {}, {}, {x1 = 1.5, x2 = 2.5, x3 = 0.25, n1 = 3, n2 = 40}
    for k = 1, 40 do A[k] = k * 0.75; B[k] = k * 3 end
    local M = {{table.unpack(A)}, {table.unpack(A, 5)}}
    local f, e = load(text:gsub("N", n, 1), "=p"); if not f then error(e .. "\n" .. text) end
    out[#out + 1] = L.show(pcall(f, A, B, T, M)) .. L.show(A[1], A[5], A[8], A[12], B[1], B[8], T.x1, T.x2, T.x3, T.n1, T.n2)
  end
  print(prog, table.concat(out, " | "))
end
