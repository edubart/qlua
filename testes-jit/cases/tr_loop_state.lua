-- regions: a numeric loop with bridges whose control values (count, step,
-- variable) a callee changes with debug.setlocal.  Integers only: another
-- type there fails an assert of Lua itself (forloop in lvm.c), so no case
-- can show the two tag checks of 'forloopm' (ljit_s_tm.c).
local function P(name, ok, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  print(name, ok, table.concat(t, " "))
end
local function ctl(n, f)
  local s, t = 0, 1
  for i = 1, n do
    s = s + i * 2; s = s ~ 5; t = t * 3 & 0xffff; t = t + s; s = s & 0xffff
    f(i)
    s = s + i; t = t ~ i
  end
  return s, t
end
local function ctl2(n, f)          -- nothing reads 'i' after the change
  local s, t = 0, 1
  for i = 1, n do
    s = s + i * 2; s = s ~ 5; t = t * 3 & 0xffff; t = t + s; s = s & 0xffff
    s = s + t; s = s * 5; s = s ~ t; s = s & 0xffff
    f(i)
  end
  return s, t
end
local function nop() end
for r = 1, 4 do P("ctl", pcall(ctl, 100, nop)) P("ctl2", pcall(ctl2, 100, nop)) end
local function slot(name)          -- of the caller's caller
  for k = 1, 30 do
    local n = debug.getlocal(3, k)
    if n == nil then return end
    if n == name then return k end
  end
end
-- the slots before 'i': count, step (its two hidden values); 'i' itself
local function try(d, v)
  local function f(i)
    if i == 20 then debug.setlocal(2, slot("i") - d, v) end
  end
  P("ctl." .. d .. "." .. v, pcall(ctl, 100, f))
  P("ctl2." .. d .. "." .. v, pcall(ctl2, 100, f))
end
for d = 0, 2 do
  for _, v in ipairs{3, 7, 0, 9} do try(d, v) end
end
