-- random loops with 'math.random': its three forms, limits of all kinds,
-- errors, results used as keys, conditions, arguments and limits
local seed = tonumber(arg[1]); math.randomseed(seed)
local R = math.random
local function pick(t) return t[R(#t)] end
local N = {"i","k","6","1","10","#t","n","i * 3","1 << 40","math.maxinteger"}
local B = {"0","-5","2.5","'7'","nil","{}","3.0","math.mininteger"}
local function call(d)
  local f = pick{"random","random","math.random"}
  local function num()
    if d > 0 and R(6) == 1 then return "(" .. call(d - 1) .. " or 1)" end
    return R(25) == 1 and pick(B) or pick(N)
  end
  local r = R(10)
  if r <= 3 then return f .. "()"
  elseif r <= 7 then return f .. "(" .. num() .. ")"
  elseif r <= 9 then return f .. "(" .. pick{"0","1","-i","k - 9","i"} .. ", " .. num() .. ")"
  else return "(select('#', " .. f .. "(" .. num() .. ")))" end
end
local p = {}
local function w(s) p[#p + 1] = s end
w(("local random = math.random; math.randomseed(%d, %d)"):format(R(1000), R(1000)))
w "local t = {} for i = 1, 20 do t[i] = i end"
w "local function mix(h, v) if math.type(v) == 'float' then v = math.floor(v * 2^53) end return (h * 31 + v) & 0xffffffffffff end"
w(("local function draw(n) %s %s end"):format(R(2) == 1 and "local x = 1" or "", "return " .. call(0)))
w "local h = 0"
w "local function run(n)\n  local k = 1\n  for i = 1, n do"
for _ = 1, R(3, 8) do
  local r = R(7)
  if r == 1 then w("    if " .. call(1) .. " < " .. pick{"0.5","3","k","i"} .. " then k = k % 7 + 1 end")
  elseif r == 2 then w "    local j = random(#t); t[i % 20 + 1], t[j] = t[j], t[i % 20 + 1]"
  elseif r == 3 then w "    h = mix(h, draw(i))"
  elseif r == 4 then w("    local a, b = " .. call(1) .. ", " .. call(1) .. "; h = mix(mix(h, a), b)")
  else w("    h = mix(h, " .. call(2) .. ")") end
end
w "  end\nend"
w(("for r = 1, 12 do print(pcall(run, r * %d)); print(h) end"):format(R(3, 12)))
w "print(h, table.concat(t, ' '), random(1 << 50))"
print(table.concat(p, "\n"))
