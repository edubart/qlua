-- memory runtime: pairs() order, #t and next() over tables built in many
-- ways (sequential, reverse, sparse, holes, shrinking, mixed keys). No
-- string keys: their order depends on the per-state random seed.
local function dump(name, t)
  local ks = {}
  for k, v in pairs(t) do ks[#ks+1] = tostring(k) .. "=" .. tostring(v) end
  print(name, #t, rawlen(t), next(t) ~= nil, table.concat(ks, " "))
end
local t = {} for i = 1, 100 do t[i] = i end dump("seq", t)
t = {} for i = 100, 1, -1 do t[i] = i end dump("rev", t)
t = {} for i = 1, 100, 3 do t[i] = i end dump("sparse3", t)
t = {} for i = 1, 50 do t[i] = i; t[i+0.25] = i end dump("mixed", t)
t = {} for i = 1, 64 do t[i] = i end for i = 1, 64, 2 do t[i] = nil end dump("holes", t)
t = {} for i = 1, 64 do t[i] = i end for i = 64, 20, -1 do t[i] = nil end t[1.5] = 1 t[2.5] = 2 dump("shrink", t)
t = {} for i = 1, 33 do t[i] = i end t[33] = nil t[32] = nil dump("border", t)
t = {} for i = 1, 20 do t[i*i] = i end dump("squares", t)
t = {} for i = -10, 10 do t[i] = i end dump("neg", t)
t = {} for i = 1, 20 do t[i + 0.5] = i; t[i] = i end dump("floats", t)
t = {[0.5]=1, 10, 20, 30, [5]=50, [100]=1} dump("ctor", t)
t = {} for i = 1, 300 do t[i] = i end for i = 1, 290 do t[i] = nil end dump("tail", t)
for _, n in ipairs{0,1,2,3,4,7,8,9,15,16,17,31,32,33,63,64,65,127,128,129,255,256,257,1000} do
  t = {} for i = 1, n do t[i] = true end
  t[n+2] = true
  local s = 0 for k in pairs(t) do s = s + 1 end
  local ks = {} for k in pairs(t) do ks[#ks+1]=k end
  print("n", n, #t, s, table.concat(ks, ",", math.max(1, #ks-5)))
  t[n+1] = true print(" after", #t)
  for i = n, 1, -1 do t[i] = nil end print(" cleared", #t, next(t))
end
t = table.move({1,2,3,4,5}, 1, 5, 3) dump("move", t)
t = {} t[1]=1 t[2]=nil t[3]=3 t[4]=4 dump("nilstore", t)
t = setmetatable({}, {__mode="k"}) local keep = {}
for i = 1, 20 do local k = {} t[k] = i; if i % 2 == 0 then keep[#keep+1] = k end end
collectgarbage() local c = 0 for k, v in pairs(t) do c = c + v end print("weak", c)
t = {} for i = 1, 1000 do t[i] = i end for i = 1, 1000 do t[i] = nil end t[true] = 1 dump("emptyarr", t)
t = {} for i = 1, 40 do t[i*1.5] = i end for i = 1, 40, 3 do t[i*1.5] = nil end for i = 41, 60 do t[i*1.5] = i end dump("hashremove", t)
t = table.pack(1, nil, 3, nil) dump("pack", t)
t = {table.unpack({1,2,3,nil,5}, 1, 5)} dump("unpack", t)
t = {} t[2^53] = 1 t[math.mininteger] = 2 t[math.maxinteger] = 3 t[-0.0] = 4 t[0/0 ~= 0/0 and 1 or 2] = 5 dump("bounds", t)
