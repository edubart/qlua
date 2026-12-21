local ops = {"+","-","*","/","%","^","//","&","|","~","<<",">>","..","<","<=","==",">",">=","~="}
local ks = {"1","2.5","0","-1","0.0","63","3"}
local mt = {__index=function(t,k) return k end}
for _, e in ipairs{"add","sub","mul","div","mod","pow","unm","idiv","band","bor","bxor","shl","shr","bnot","concat","len","lt","le","eq"} do
  mt["__"..e] = function(a, b) return e end
end
local obj = setmetatable({}, mt)
local fs = {}
for _, op in ipairs(ops) do
  fs[#fs+1] = {op.." rr", load("local a, b = ... local c = a "..op.." b return c")}
  fs[#fs+1] = {op.." loop", load("local a, b = ... local s = a for i = 1, 3 do s = (s "..op.." b) if type(s) == 'boolean' then s = a end end return s")}
  fs[#fs+1] = {op.." if", load("local a, b = ... if a "..op.." b then return 1 else return 2 end")}
  for _, k in ipairs(ks) do
    fs[#fs+1] = {op.." rk"..k, load("local a = ... return a "..op.." "..k)}
    fs[#fs+1] = {op.." kr"..k, load("local a = ... return "..k.." "..op.." a")}
    fs[#fs+1] = {op.." ifk"..k, load("local a = ... if a "..op.." "..k.." then return 1 end return 2")}
    fs[#fs+1] = {op.." ifkn"..k, load("local a = ... if not (a "..op.." "..k..") then return 1 end return 2")}
  end
end
fs[#fs+1] = {"unm", load("local a = ... return -a")}
fs[#fs+1] = {"bnot", load("local a = ... return ~a")}
fs[#fs+1] = {"len", load("local a = ... return #a")}
fs[#fs+1] = {"not", load("local a = ... return not a")}
local seq = {{3, 4}, {3.5, 2}, {7, 0}, {-0.0, 0.0}, {0/0, 1}, {math.maxinteger, 1}, {math.mininteger, -1},
  {"12", "3"}, {"0x7", 2}, {2^63, 1}, {1e308, 1e308}, {"a", "b"}, {obj, 1}, {1, obj}, {{}, 1}, {nil, 1}, {true, false}, {5, 2}}
for _, p in ipairs(fs) do
  local name, f = p[1], p[2]
  local out = {}
  for _, s in ipairs(seq) do
    for rep = 1, 4 do
      local ok, v = pcall(f, s[1], s[2])
      if rep == 4 then out[#out+1] = (ok and "" or "E:") .. (type(v) == "table" and "tbl" or tostring(v)) .. "/" .. (math.type(v) or type(v)) end
    end
  end
  print(name, table.concat(out, " "))
end
