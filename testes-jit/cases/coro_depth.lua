-- random chains of ways to nest calls, down to a C stack overflow / yield / error at the bottom
local seed = tonumber(arg and arg[1] or os.getenv("DS")) or 1
local ROUNDS = 250
local rs = seed * 7919 + 1
local function rnd(n) rs = (rs * 1103515245 + 12345) & 0x7fffffff return (rs >> 12) % n end
local yield, wrap, create, resume, close = coroutine.yield, coroutine.wrap, coroutine.create, coroutine.resume, coroutine.close
local pat, np, lim, bottom, maxd, log = {}, 1, 0, 0, 0, {}
local go
local function ret(e) log[#log + 1] = "h"; return e end
local K = {
  function(k) return go(k) end,
  function(k) local a = go(k); return a + 1 end,
  function(k) local s = 0; for i = 1, 3 do if i == 2 then s = s + go(k) else s = s + i end end return s end,
  function(k) local ok, e = pcall(go, k); if not ok then log[#log + 1] = k; if k % 2 == 0 then error(e, 0) end return 1 end return e end,
  function(k) local ok, e = xpcall(go, ret, k); if not ok then log[#log + 1] = -k; return 2 end return e end,
  function(k) local x <close> = setmetatable({}, {__close = function() log[#log + 1] = "c" .. k end}); return go(k) end,
  function(k) local r; do local x <close> = setmetatable({}, {__close = function() r = go(k) end}) end return r end,
  function(k) return setmetatable({}, {__index = function(t, i) return go(i) end})[k] end,
  function(k) return setmetatable({}, {__add = function(t, i) return (go(i)) end}) + k end,
  function(k) return #setmetatable({}, {__len = function(t) return go(k) end}) end,
  function(k) return setmetatable({}, {__call = function(t, i) return go(i) end})(k) end,
  function(k) local r = 0; if setmetatable({}, {__lt = function(t, i) r = go(i); return true end}) < k then r = r + 1 end return r end,
  function(k) return ("" .. setmetatable({}, {__concat = function(t, i) return "x" .. go(k) end})) and k end,
  function(k) for a in function(s, c) if not c then return go(k) or 1 end end do return a end end,
  function(k) return wrap(function(a) return go(a) end)(k) end,
  function(k) local co = create(go); local ok, e = resume(co, k)
    while ok and coroutine.status(co) == "suspended" do log[#log + 1] = "s"; ok, e = resume(co, yield(e)) end
    if not ok then log[#log + 1] = "r"; error(e, 0) end return e end,
  function(k) local r; table.sort({2, 1}, function() r = r or go(k); return false end); return r end,
  function(k) local r = 0; string.gsub("a", "a", function() r = go(k) end); return r end,
  function(k) local r; tostring(setmetatable({}, {__tostring = function() r = go(k); return "" end})); return r end,
  function(k) return (select(2, 1, go(k))) end,
  function(k, ...) local v = {...}; return (go(k, k, ...)) end,
}
go = function(k)
  if k > maxd then maxd = k end
  if k >= lim then
    if bottom == 0 then return 1
    elseif bottom == 1 then return (tonumber(yield(k)) or 1)
    elseif bottom == 2 then error("bottom", 0)
    elseif bottom == 3 then local a = yield(k); a = yield(a); error({}, 0)
    else local x; return x.y end
  end
  return K[pat[k % np + 1]](k + 1) or 0
end
for round = 1, ROUNDS do
  np = rnd(6) + 1
  local only = round % 4
  for i = 1, np do pat[i] = only == 0 and rnd(3) + 1 + rnd(2) * 5 or rnd(#K) + 1 end
  lim = (round % 3 == 0) and 3000 or rnd(120) + 1
  bottom = rnd(5); maxd = 0; log = {}
  local out
  if rnd(4) == 0 then out = table.pack(pcall(go, 1))
  else
    local co = create(go); out = {}
    for q = 1, 6 do
      local ok, e = resume(co, 1)
      out[#out + 1] = tostring(ok); out[#out + 1] = type(e) == "table" and "T" or e
      if coroutine.status(co) == "dead" then break end
    end
    local ok, e = close(co); out[#out + 1] = tostring(ok); out[#out + 1] = type(e) == "table" and "T" or e
  end
  for i = 1, #out do local s = type(out[i]) == "table" and "T" or tostring(out[i]); out[i] = #s > 200 and s:sub(1, 90) .. "..." .. s:sub(-90) or s end
  local h = 0
  for i = 1, #log do for j = 1, #tostring(log[i]) do h = (h * 31 + tostring(log[i]):byte(j)) & 0xffffffff end end
  print(round, table.concat(pat, ",", 1, np), lim, bottom, maxd, #log, h, table.concat(out, " "))
end
