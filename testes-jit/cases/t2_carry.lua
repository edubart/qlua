-- the float that a loop stored last is in a register for the load of the next
-- turn, 'v[i] = f(v[i - 1])' ('carry', ljit_r_tr.c): what may make it another
-- item, or the item another value
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local N <const> = 60
local function new (k) local t = {} for i = 1, N + 2 do t[i] = i % 5 + k end return t end
local function sum (t) local s = 0 for i = 1, N + 2 do s = s * 1.0009765625 + (tonumber(t[i]) or 7) end
  return string.format("%.17g", s) end
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and string.format("%.17g", t[i]) or tostring(t[i]) end
  return table.concat(t, " ")
end

-- the forms: by the index, by it plus a constant, several loads, nests
local forms = {
  function (t) for i = 2, N do t[i] = t[i] + t[i - 1] * 0.5 end end,
  function (t) for i = 1, N do t[i + 1] = t[i] * 0.5 + 1 end end,
  function (t) for i = 3, N do t[i - 1] = t[i - 2] * 0.5 + t[i] end end,
  function (t) for i = 3, N do t[i] = t[i - 1] * 0.5 + t[i - 2] * 0.25 end end,
  function (t) for i = 2, N do t[i] = t[i - 1] * 0.5 + t[i - 1] end end,
  function (t) for r = 1, 5 do for i = 2, N do t[i] = t[i - 1] * 0.5 + t[i + 1] * 0.25 end end end,
  function (t) local s = 0.0 for i = 2, N do s = s + t[i - 1]; t[i] = s * 0.5; s = s + t[i - 1] + t[i] end t[1] = s end,
  function (t) for i = 2, N do t[i] = 1.5; t[i] = t[i - 1] * 0.5 + t[i] end end,
  function (t) for i = N, 2, -1 do t[i] = t[i - 1] * 0.5 + 1 end end,
  function (t) for i = 4, N, 1 do t[i] = t[i - 1] * 0.5 + 1 end for i = 4, N do t[i] = t[i - 1] * 0.5 + 1 end end,
  function (t) for i = 2, N do if i % 3 ~= 0 then t[i] = t[i - 1] * 0.5 + 1 end end end,
  function (t) for i = 2, N do if i % 3 ~= 0 then t[i] = t[i - 1] * 0.5 + 1 else t[i + 1] = 0.25 end end end,
  function (t) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; if t[i] > 1.9 then t[i] = 0.25 end end end,
}
for k, f in ipairs(forms) do
  case("form " .. k, function () local t = new(0.5); f(t); return sum(t) end)
end

-- steps: of the program, and of debug.setlocal in a loop written without one
local function step (t, k) for i = 5, N - 5, k do t[i] = t[i - 1] * 0.5 + 1 end end
case("steps", function ()
  local r = {}
  for _, k in ipairs{1, 2, 3, 1} do local t = new(0.5); step(t, k); r[#r + 1] = sum(t) end
  return table.concat(r, " ")
end)
local function plain (t, n) for i = 2, n do t[i] = t[i - 1] * 0.5 + 1 end end
for _ = 1, 100 do plain(new(0.5), N) end
case("setlocal step", function ()
  local t, k = new(0.5), 0
  debug.sethook(function ()
    k = k + 1
    if k == 12 then
      for q = 1, 20 do   -- the step: the state after the count
        local nm = debug.getlocal(2, q)
        if nm == "(for state)" then debug.setlocal(2, q + 1, 2); break end
      end
      debug.sethook()
    end
  end, "l")
  plain(t, N // 2 - 1); debug.sethook()
  return sum(t)
end)
case("setlocal table", function ()
  local t, u, k = new(0.5), new(3.25), 0
  debug.sethook(function ()
    k = k + 1
    if k == 12 then debug.setlocal(2, 1, u); debug.sethook() end
  end, "l")
  plain(t, N); debug.sethook()
  return sum(t) .. sum(u)
end)

-- the same table by another name, and another table by the same name
local function two (t, u) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; u[i] = t[i] * 0.25 end end
local function put (t, k, v) t[k] = v end
local function inl (t, u) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; put(u, i, 0.125) end end
local function byfloat (t, u) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; u[i * 1.0] = 0.125 end end
local function bykey (t, u, k) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; u[k] = 0.125; k = k + 1 end end
local function bystr (t, u, k) local s = 0.0
  for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; s = s + t[i]; u[k] = i * 0.125; if i > 20 then k = i + 1 end end return s end
local function swap (t, u) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; t, u = u, t end end
local function other (t, u) for i = 2, N do t[i] = t[i - 1] * 0.5 + 1; if i % 7 == 0 then t = u end end end
for k, f in ipairs{two, inl, byfloat, bykey, swap, other} do
  for _, same in ipairs{false, true} do
    case("names " .. k .. tostring(same), function ()
      local t = new(0.5); local u = same and t or new(2.5)
      f(t, u, 2); return sum(t) .. sum(u)
    end)
  end
end
case("names str", function () local t = new(0.5); return show(bystr(t, t, "x"), sum(t)) end)
case("rows", function ()   -- another row for each run of the inner loop
  local m = {}
  for r = 1, 8 do m[r] = new(r * 0.5) end
  for y = 2, 7 do
    local v, up = m[y], m[y - 1]
    for x = 2, N do v[x] = v[x - 1] * 0.5 + up[x] end
    m[y], m[y - 1] = up, v
    v = up
    for x = 2, N do v[x] = v[x - 1] * 0.5 + 1 end
  end
  local s = ""
  for r = 1, 8 do s = s .. sum(m[r]) .. " " end
  return s
end)

-- another type or no value stored, late; and errors
for k, odd in ipairs{3, "7", false, {}} do
  case("odd " .. k, function ()
    local t = new(0.5)
    local function f (n) for i = 2, n do t[i] = i == 40 and odd or t[i - 1] * 0.5 + 1 end end
    local ok, e = pcall(f, N)
    return show(ok, (tostring(e):gsub("0x%x+", ""))) .. sum(t)
  end)
end

-- the region is left between the store and the load, and entered again: a
-- load of another type, a compare that is seldom true, a hook, a call
local function leave (t, u, ev)
  local s = 0.0
  for i = 2, N do
    t[i] = t[i - 1] * 0.5 + 1
    s = s + u[i]
    if i % 16 == 0 and ev then ev(t, i) end
  end
  return s
end
local evs = {false, function () end, function (t, i) t[i] = 100.5 end, function (t, i) t[i] = 3 end,
  function (t, i) debug.setlocal(2, 1, new(9.5)) end,
  function (t, i) debug.sethook(function () t[i] = 50.5; debug.sethook() end, "l") end}
for k, ev in ipairs(evs) do
  case("leave " .. k, function ()
    local t, u = new(0.5), new(1.5)
    for i = 10, N, 13 do u[i] = i end
    return show(leave(t, u, ev), sum(t))
  end)
end
case("hook", function ()   -- sees every item in the table
  local t, r, k = new(0.5), {}, 0
  local function f (n)
    for i = 2, n do
      t[i] = t[i - 1] * 0.5 + i
      if i == 30 then debug.sethook(function () k = k + 1; r[k] = show(t[30], t[31], t[32]) end, "l") end
      if i == 33 then debug.sethook() end
    end
  end
  f(N)
  return table.concat(r, ",") .. sum(t)
end)
-- '__index' and '__newindex' where an item is absent
case("absent", function ()
  local t = setmetatable({0.5}, {__index = function (_, k) return -k end,
                                 __newindex = function (t, k, v) rawset(t, k, v * 2) end})
  for i = 2, N do t[i] = t[i - 1] * 0.5 + 1 end
  return sum(t)
end)
