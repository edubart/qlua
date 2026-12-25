-- random programs with small functions that are inlined and get constants:
-- integers and floats of any size, too few or too many arguments, methods,
-- operators, recursion, and debug.setlocal in between
local _, R, pick, w, finish = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local ints={"0","1","2","3","-1","-2","5","7","8","16","63","64","100","255","1000","0x7fffffffffffffff","9007199254740993","-9007199254740993","70000","-0x7fffffffffffffff","0x8000000000000000"}
local flts={"0.0","-0.0","1.0","2.0","3.0","0.5","-1.5","7.25","1e300","2.0^53","1e400","-1e400","255.0","70000.0","4294967295.0","9223372036854775808.0","1e-3"}
local small={"0","1","2","3","4","5","-1","-2","7","0.0","1.0","2.0","0.5","3.5","10","255","6.0"}
local wild=R(4)==1
local function const() local r=R(20) if wild and r<=5 then return pick(ints) elseif wild and r<=9 then return pick(flts) elseif r==20 then return "nil" elseif r==19 then return pick{"true","false",'"7"','"x"'} end return pick(small) end
local function P(...) w(table.concat{...}) end
local np={} local vars -- current vars
local nfun=R(3,6)
local depth=0 local expr
local bitok
local function call(k,inner) local n=np[k] local a={} local c=R(12)
  local na=n if c==1 then na=n-1 elseif c==2 then na=n+1 end
  for i=1,na do local r=R(10) a[i]= r<=6 and const() or r<=9 and pick(vars) or (r==10 and depth<3 and expr() or pick(vars)) end
  local as=table.concat(a,", ")
  local r=R(24)
  if r==1 then return "select(2, pcall(f"..k..(as=="" and "" or ", ")..as.."))" 
  elseif r==2 and #a>0 then return "(o"..k.."("..as.."))"
  elseif r==3 and #a>0 then return "o"..k..":m("..as..")"
  elseif r==4 and #a>0 then return "(o"..k.." + "..a[1]..")"
  elseif r==5 then return "alt[("..pick(vars).." == "..const()..") and "..k.." or "..R(nfun<k and k or k).."]("..as..")" end
  return "f"..k.."("..as..")" end
local maxf=0
function expr() depth=depth+1 local r=R(26) local e
  if depth>3 then e=R(2)==1 and const() or pick(vars)
  elseif r<=5 then e=pick(vars) elseif r<=7 then e=const()
  elseif r<=15 then e="("..expr().." "..pick{"+","-","*","+","-","*","/","//","%"}.." "..expr()..")"
  elseif r==16 then e="("..pick(vars).." "..pick{"&","|","~","<<",">>"}.." "..(R(3)==1 and const() or pick(vars))..")"
  elseif r<=18 then e="("..pick(vars).." "..pick{"<","<=","==","~=",">",">="}.." "..expr().." and "..expr().." or "..expr()..")"
  elseif r==19 then e="("..pick(vars).." or "..expr()..")"
  elseif r==20 then e="("..pick(vars).." and "..expr()..")"
  elseif r==21 and R(3)==1 then e="(tonumber("..pick(vars).." .. "..const()..") or 3)"
  elseif r==21 then e="-"..pick(vars) e="("..e..")"
  elseif r==22 then e="(T["..pick(vars).."] or "..const()..")"
  elseif maxf>0 then e=call(R(maxf)) else e=pick(vars) end
  depth=depth-1 return e end
local cond=function() local r=R(6) if r==1 then return pick(vars) elseif r==2 then return "not "..pick(vars) end return pick(vars).." "..pick{"<","<=","==","~=",">",">="}.." "..(R(2)==1 and const() or pick(vars)) end
local stmts local nl=0
local par
local function assignable() for _=1,20 do local v=pick(vars) if not v:find("^[ij]") then return v end end return "s" end
local function stmt(d,infn) local r=R(22)
  if r<=5 then nl=nl+1 local v="v"..nl P("local ",v," = ",expr()) vars[#vars+1]=v
  elseif r<=8 then P("s = s * 0.5 + (tonumber(",expr(),") or 1)")
  elseif r<=10 then P(assignable()," = ",expr())
  elseif r<=14 and d<3 then P("if ",cond()," then") stmts(d+1,infn) if R(2)==1 then P("else") stmts(d+1,infn) end P("end")
  elseif r<=16 and d<2 then nl=nl+1 local v="j"..nl local lim=R(3) if lim==1 then P("for ",v," = 1, clim(",pick(vars),") do") elseif lim==2 and par then P("for ",v," = ",par,", clim(",par,"), ",pick{"1","2"}," do") else P("for ",v," = ",const()=="nil" and "2" or "1",", 3 do") end
    local n=#vars vars[#vars+1]=v stmts(d+1,infn) while #vars>n do vars[#vars]=nil end P("end")
  elseif r==17 and d<2 then nl=nl+1 local v="w"..nl P("local ",v," = 0 while ",v," < 3 and ",cond()," do ",v," = ",v," + 1") stmts(d+1,infn) P("end")
  elseif r==18 and par then P("do local function g () ",par," = ",expr()," return ",par," end s = s + (tonumber(g()) or 0) end")
  elseif r==19 then P("if hit() then see() end")
  elseif r==20 then P("if hit() then ","setl(",R(1,3),", ",const(),") end")
  elseif r==21 then P("T[",pick(small),"] = ",expr()) 
  elseif r==22 and infn then P("if ",cond()," then return ",expr()," end")
  end end
function stmts(d,infn) local n=#vars for _=1,R(d==0 and 3 or 2) do stmt(d,infn) end while #vars>n do vars[#vars]=nil end end
P[[local N = tonumber(arg and arg[1]) or 120
local T = {[0]=1,2,3.5,4,5,[2.5]=6} local H, HP = 0, 97
local getlocal, setlocal, tonumber, pcall, select = debug.getlocal, debug.setlocal, tonumber, pcall, select
local log, nlog = 0, 0
local fmt = string.format
local function str (v) return type(v) == "number" and (math.type(v) == "integer" and fmt("%d", v) or v ~= v and "nan" or fmt("%.10g", v).."f") or type(v) == "string" and v or tostring(v) end
local function note (x) nlog = nlog + 1 x = str(x) for i = 1, #x do log = (log * 31 + x:byte(i)) % 1000000007 end end
local function hit () H = H + 1 return H % HP == 0 end
local function see () for q = 1, 30 do local n, v = getlocal(2, q) if not n then break end if n:sub(1, 1) ~= "(" then note(n) if type(v) ~= "table" and type(v) ~= "function" then note(v) end end end end
local function setl (k, v) local n, o = getlocal(2, k) if n and type(o) == "number" and n:sub(1,1) ~= "(" and n ~= "s" and n:sub(1,1) ~= "w" then setlocal(2, k, v) end end
local function clim (x) x = tonumber(x) or 2 if x ~= x or x > 4 then return 4 end return x end
local alt = {}]]
for k=1,nfun do np[k]=R(1,4) local ps={} vars={} for i=1,np[k] do ps[i]="p"..i vars[i]=ps[i] end
  par=pick(ps)
  if R(4)==1 and k>1 then -- a leaf in one expression
    P("local function f",k," (",table.concat(ps,", "),") return ",expr(),R(5)==1 and ", "..expr() or ""," end")
  elseif R(8)==1 then local rest={} for i=2,np[k] do rest[#rest+1]=pick{"p"..i,const()} end
    P("local f",k," function f",k," (",table.concat(ps,", "),") p1 = tonumber(p1) or 0 if p1 <= 0 or p1 > 5 then return ",expr()," end return f",k,"(p1 - 1",#rest>0 and ", " or "",table.concat(rest,", "),") end")
  elseif R(3)==1 then P("local function f",k," (",table.concat(ps,", "),") if ",cond()," then return ",expr()," elseif ",cond()," then return ",expr()," end return ",expr()," end")
  else P("local function f",k," (",table.concat(ps,", "),") local s = 0") stmts(0,true) P("return s + (tonumber(",expr(),") or 0) end") end
  P("alt[",k,"] = f",k) maxf=k
  P("local o",k," = setmetatable({}, {__call = function (self, ...) return f",k,"(...) end, __add = function (a, b) return f",k,"(b, ",const(),") end}) o",k,".m = function (self, a, b) return f",k,"(a, b, ",const(),") end")
end
local nm=R(1,3)
for m=1,nm do vars={"i","x"} par=nil P("local function main",m," (n) local s, x = 0, ",pick(small)," for i = 1, n do")
  if R(2)==1 then P("if i % 40 == 0 then x = ",pick{"i","i * 0.5","1","2.5","0"}," end") end
  for _=1,R(4) do if R(3)==1 then stmt(1,false) else P("s = s * 0.5 + (tonumber(",call(R(nfun)),") or 1)") if R(3)==1 then P("note(",call(R(nfun)),")") end end end
  P("if s ~= s or s > 1e15 or s < -1e15 then s = 1 end note(s) end return s end") end
P("local function msg (e) note(tostring(e)) return str(e) end")
for _=1,2 do for m=1,nm do P("print(",m,", select(1, xpcall(main",m,", msg, N)), log, nlog)") end end
P("for k = 1, #alt do for _, c in ipairs{1, 2.5, 0, -3} do for q = 1, 20 do local ok, v = pcall(alt[k], c, q, 2, q) note(v) end end end print(log)")
for m=1,nm do P("local ok, e = xpcall(main",m,", msg, 30) print(ok, str(e), log)") end
finish()
