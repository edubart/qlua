-- fuzzgen_live.lua: random programs with more live integers, floats and tables than
-- registers, for fuzz.sh --gen live.  usage: lua fuzzgen_live.lua SEED
-- One hot loop of short statements that read and write them in every way: operands,
-- keys (integers, floats, constants), rows, fields, upvalues, inlined callees, with
-- calls of C functions in between, which destroy the scratch register (ISCR,
-- ljit_r_tr.c).  Late, a value or an item gets another type or goes away.
-- Rules for generators: README.md.
local seed=tonumber(arg[1]); math.randomseed(seed)
local R=math.random
local function pick(t) return t[R(#t)] end
local ints={} for i=1,R(5,9) do ints[i]="i"..i end
local flts={} for i=1,R(1,8) do flts[i]="f"..i end
local out={} local function o(s,...) out[#out+1]=select("#",...)==0 and s:gsub("%%%%","%%") or s:format(...) end
local function I() return pick(ints) end
local function F() return pick(flts) end
local function K() local r=R(6) if r==1 then return "("..I().." & 7) + 1" elseif r==2 then return "k" elseif r==3 then return "k2" elseif r==4 then return "kf" elseif r==5 then return tostring(R(8)) else return "i % 8 + 1" end end
local stm={
 function() return ("%s = big(%s, %s, p, x, %s)"):format(I(),I(),I(),K()) end,
 function() return ("%s = big(%s, k, p, x, %s) + big(%s, k2, u.t, x, %s)"):format(I(),I(),K(),I(),K()) end,
 function() return ("up1 = up1 + %s; %s = up2[%s] + up1; up2[%s] = %s"):format(I(),I(),K(),K(),I()) end,
 function() return ("up2[%s], p[%s] = p[%s], up2[%s]"):format(K(),K(),K(),K()) end,
 function() return ("%s = floor(x[%s] * 1.5) ~ (%s // 3)"):format(I(),K(),I()) end,
 function() return ("%s = %s + #rows[%s] + max(%s, %s, i)"):format(I(),I(),K(),I(),I()) end,
 function() return ("obj:add(%s); %s = obj.v; obj.v = obj.v %% 1000"):format(I(),I()) end,
 function() return ("obj.w = obj.w * 0.5 + %s; %s = obj.w"):format(pick{F(),I()},F()) end,
 function() return ("while %s > 100 do %s = %s >> 1; %s = %s + p[%s] end"):format(I(),ints[1],ints[1],I(),I(),K()):gsub("while (i%d+)","while "..ints[1]) end,

 function() return ("%s = %s %s %s"):format(I(),I(),pick{"+","-","*","&","|","~","<<",">>"},I()) end,
 function() return ("%s = %s %s sh"):format(I(),pick{I(),"s8","5"},pick{"<<",">>","&","~","|"}) end,
 function() return ("%s = sf %s %s"):format(I(),pick{"<<",">>","&","~","|"},pick{I(),"3"}) end,
 function() return ("%s = %s %s ((%s & 15) + 1)"):format(I(),I(),pick{"//","%"},I()) end,
 function() return ("%s = %s %s k"):format(I(),I(),pick{"//","%"}) end,
 function() return ("%s = %s %s %d"):format(I(),I(),pick{"//","%"},pick{3,7,8,16,-5}) end,
 function() return ("%s = p[%s]"):format(I(),K()) end,
 function() return ("%s = u.t[%s]"):format(I(),K()) end,
 function() return ("p[%s] = %s"):format(K(),pick{I(),"i","5","k"}) end,
 function() return ("%s = x[%s]"):format(F(),K()) end,
 function() return ("x[%s] = %s"):format(K(),pick{F(),F(),"1.5"}) end,
 function() return ("%s = %s + rows[%s][%s]"):format(I(),I(),K(),K()) end,
 function() return ("local r = rows[%s]; r[%s] = %s; %s = %s ~ r[%s]"):format(K(),K(),I(),I(),I(),K()) end,
 function() return ("%s = m%s(%s, %s, %s)"):format(I(),pick{"in","ax"},I(),I(),I()) end,
 function() return ("%s = m%s(%s, %s)"):format(F(),pick{"in","ax"},F(),F()) end,
 function() return ("%s = floor(%s) + %s"):format(I(),F(),I()) end,
 function() return ("%s = exp(-(%s & 7) * 0.25) + %s"):format(F(),I(),F()) end,
 function() return ("%s = fmod(%s, (%s & 7) + 1)"):format(F(),F(),I()) end,
 function() return ("%s = %s %s %s"):format(F(),pick{F(),I()},pick{"+","-","*"},F()) end,
 function() return ("%s = ((%s & 3) + 0.5) ^ (%s & 3)"):format(F(),I(),I()) end,
 function() return ("if %s %s %s then %s = %s + 1 end"):format(I(),pick{"<","<=","==","~=",">"},pick{I(),"7",F()},I(),I()) end,
 function() return ("if %s < %s and %s ~= %s and k == %s then %s = -%s end"):format(I(),I(),I(),I(),I(),I(),I()) end,
 function() return ("for j, v in ipairs(%s) do %s = %s + v * j; if v == %s then break end end"):format(pick{"p","rows[k]","short"},I(),I(),I()) end,
 function() return ("for j = 1, %s & 3 do %s = %s + j; %s = %s ~ p[j] end"):format(I(),I(),I(),I(),I()) end,
 function() return ("%s, %s, %s = %s, %s, %s"):format(ints[1],ints[2],ints[3],I(),I(),I()) end,
 function() return ("%s = add(%s, %s)"):format(I(),I(),I()) end,
 function() return ("%s = u.n; u.n = %s"):format(I(),I()) end,
 function() return ("%s = tostring(%s) == '1' and 1 or %s"):format(I(),I(),I()) end,
}
o"local min, max, floor, exp, fmod, ipairs, tostring = math.min, math.max, math.floor, math.exp, math.fmod, ipairs, tostring"
o"local function add(a, b) return a + b * 2 end"
local cb={} for i=1,R(1,4) do cb[i]=pick{"a = a ~ (b << 2.0)","b = b + p[(a & 7) + 1]","c = c + max(a, b, c)","y = y + x[(b & 7) + 1] * a","p[k] = a & 63","c = c + floor(y)","a = a - b * c","if a < c then b = b + 1 end","y = exp(-(a & 3)) + b","a = (a // ((b & 7) + 1)) % 1000","up1 = up1 ~ c"} end
o"local up1, up2 = 1, {1,2,3,4,5,6,7,8}"
o"local C = {} C.__index = C function C:add(n) self.v = self.v + (n & 255) end local obj = setmetatable({v = 1, w = 0.5}, C)"
o("local function big(a, b, p, x, k) local c, y = 1, 0.5; %s; if y > 1e6 or y ~= y then y = 0.5 end; return a + b + c + floor(y) end",table.concat(cb,"; "))
o"local function show(...) local t = table.pack(...) for i = 1, t.n do local v = t[i] t[i] = math.type(v) == 'float' and string.format('%%.13g', v ~= v and 0.0 or v) or tostring(v) end print(table.concat(t, ' ')) end"
o"local function mk() local p, x, rows = {}, {}, {} for i = 1, 8 do p[i] = i * 3; x[i] = i * 0.75; rows[i] = {} for j = 1, 8 do rows[i][j] = i * j end end return p, x, rows, {t = {8,7,6,5,4,3,2,1}, n = 3}, {1, 2} end"
o("local function f(n, bad, p, x, rows, u, short)")
for i,v in ipairs(ints) do o("  local %s = %d",v,R(-9,99)) end
for i,v in ipairs(flts) do o("  local %s = %d.25",v,R(-9,9)) end
o"  local k, k2, kf, s8, sh, sf = 1, 2, 3.0, 8, 2.0, 5.0"
o"  for i = 1, n do"
o"    k = i %% 8 + 1; k2 = (k2 + k) %% 8 + 1; kf = k2 + 0.0; sh = (i & 7) + 0.0; sf = i + 0.0"
o("    if i == n - 20 then if bad == 1 then p[3] = 2.0 elseif bad == 2 then u.t[k] = 0.0 elseif bad == 3 then %s = %s + 0.0 elseif bad == 4 then rows[4][2] = '7' elseif bad == 5 then x[2] = 3 elseif bad == 6 then rows[k2] = nil end end",ints[1],ints[1])
for s=1,R(4,12) do o("    do %s end",(pick(stm)())) end
for _,v in ipairs(flts) do o("    if not (%s < 1e9 and %s > -1e9) then %s = 0.5 end",v,v,v) end
o"  end"
o("  return %s, %s, k, k2, u.n, p[1], p[2], p[3], x[1], x[2]",table.concat(ints,", "),table.concat(flts,", "))
o"end"
o"for bad = 0, 6 do for r = 1, 3 do show(pcall(f, 50, 0, mk())) end; show(pcall(f, 60, bad, mk())); show(pcall(f, 60, bad, mk())) end"
print(table.concat(out,"\n"))
