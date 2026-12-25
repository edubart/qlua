-- The library intrinsics (ljit_s_intr.c) leave in the
-- dead slots above the call what the C function pushed there in stock
-- Lua (its result at R[A] + B; string.char's buffer placeholder above
-- it): a later callee (here __index) sees those slots through
-- debug.getlocal as "(temporary)".  Each body fills its registers with
-- sentinels first; run by run.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

-- (a GC cycle clears the dead slots, at points that depend on the engine's
-- own allocations)
collectgarbage("stop")

local trig = setmetatable({}, {__index = function (t, k)
  local out = {}
  for i = 1, 10 do
    local n, v = debug.getlocal(2, i)
    if not n then break end
    out[#out + 1] = n .. "=" .. (type(v) == "string" and v or
                                 type(v) == "number" and tostring(v) or
                                 type(v))
  end
  return table.concat(out, " ")
end})

local calls = {
  type1 = "type(x)",
  sub2 = "string.sub(x, 2)",
  sub3 = "string.sub(x, 2, 3)",
  ssub = "x:sub(2, 3)",
  char = "string.char(65)",
  selh = "select('#', x, x)",
  seln = "select(2, x, 7)",
  -- (not "select('#', ...)": its arguments are not copied to dead slots)
  sqrt = "math.sqrt(4)",
  floorf = "math.floor(2.5)",
  floori = "math.floor(3)",
  absi = "math.abs(-3)",
  absf = "math.abs(-2.5)",
  byte = "string.byte(x, 2)",
  ceilf = "math.ceil(2.5)",
  ceili = "math.ceil(3)",
  toint = "math.tointeger(3.0)",
  tointf = "math.tointeger(3.5)",
  mtypei = "math.type(1)",
  mtypen = "math.type(x)",
  sin = "math.sin(1)",
  atan = "math.atan(1)",
  log = "math.log(2)",
  min = "math.min(2, 1.5)",
  max = "math.max(2, 1.5)",
  fmodi = "math.fmod(7, 3)",
  fmodf = "math.fmod(7, 2.5)",
  ult = "math.ult(1, 2)",
  byteo = "string.byte(x, 9)",
  -- called without a C frame (ljit_r_lib.c)
  tostrs = "tostring(x)",
  tostri = "tostring(17)",
  tostrf = "tostring(1.5)",
  fmtn = "string.format('%s %5s', 17, x)",
  concat = "table.concat({'p', 'q'})",
  concats = "table.concat({'p', 'q'}, '-')",
  remove = "table.remove({5, 6, 7})",
  remove1 = "table.remove({5, 6, 7}, 1)",
  insert = "table.insert({5, 6, nil}, 8)",
  insert0 = "table.insert({5, 6, 7, nil}, 4, 8)",
  insert1 = "table.insert({5, 6, 7, nil}, 1, 8)",
  unpack = "table.unpack({5, 6, 7})",
  unpack0 = "table.unpack({5, 6, 7}, 5)",
  unpack2 = "table.unpack({5, 6, 7}, 2, 5)",
  min3 = "math.min(5, 4, 6)",
  max3 = "math.max(5.5, 4.5, 6.5)",
  bytes = "string.byte(x, 1, 3)",
  byte1 = "string.byte(x)",
  chars = "string.char(65, 66, 67)",
  lower = "string.lower('ABC')",
  upper = "string.upper('abc')",
  setmt = "setmetatable({}, {})",
  ipairs = "select(3, ipairs(x))",
  ipairs1 = "type(ipairs(x))",
  format = "string.format('%d', 5)",
  formats = "string.format('%s%d%s', x, 5, x)",
  format1 = "string.format('%s', x)",
  formatl = "string.format('literal')",
}
local names = {}
for k in pairs(calls) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local f = assert(load(([[  -- (a chunk: tier 2 does not take it as a whole)
    local trig, x = ...
    do local a, b, c, d, e, f, g = "S1", "S2", "S3", "S4", "S5", "S6", "S7" end
    local t = %s
    local s = trig.x
    return s]]):format(calls[k])))
  case("deadslots." .. k, function () return f(trig, "hello", 1, 2) end)
end
