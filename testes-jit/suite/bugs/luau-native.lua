-- From Luau (tests/conformance/native.luau): programs that a fuzzer found to
-- break its native code generator, translated to Lua 5.5 (compound assignments,
-- types and string interpolation written out; those about vectors and buffers
-- left out).  They read undefined globals and call wrong things on purpose.
-- This file is part of the Luau programming language and is licensed under MIT License.
-- Copyright (c) 2019-2026 Roblox Corporation; Copyright (c) 1994-2019 Lua.org, PUC-Rio.
local L = dofile "../_lib.lua"
local M = 0xffffffff
local function int(x) x = x + 0; return math.floor(x % 2 ^ 32) | 0 end
local bit32 = {
  band = function(...) local r = M for _, v in ipairs{...} do r = r & int(v) end return r end,
  bor = function(...) local r = 0 for _, v in ipairs{...} do r = r | int(v) end return r end,
  bxor = function(...) local r = 0 for _, v in ipairs{...} do r = r ~ int(v) end return r end,
  bnot = function(x) return ~int(x) & M end, btest = function(...) return int((...)) ~= 0 end,
  extract = function(x, f, w) w = w or 1; if f < 0 or f + w > 32 then error("out of range") end return int(x) >> f & (1 << w) - 1 end,
  arshift = function(x, n) x = int(x); n = int(n); if x >> 31 == 1 then x = x | ~M end return n > 31 and (x < 0 and M or 0) or x // (1 << n) & M end,
}
local F = {}
F[#F + 1] = {"fuzzfail2", function()
  local _
  do
    repeat
      _ = type(_),{_=_,}
      _ = _(_._)
    until _
  end
end}

F[#F + 1] = {"fuzzfail3", function()
  function _(...)
    _({_,_,true,},{...,},_,not _)
  end
  _()
end}

F[#F + 1] = {"fuzzfail4", function()
  local _ = setmetatable({},setmetatable({_=_,},_))
  return _(_:_())
end}

F[#F + 1] = {"fuzzfail5", function()
  local _ = bit32.band
  _(_(_,0),_)
  _(_,_)
end}

F[#F + 1] = {"fuzzfail6", function(_)
  return bit32.extract(_,671088640,_)
end}

F[#F + 1] = {"fuzzfail7", function(_)
  return bit32.extract(_,_,671088640)
end}

F[#F + 1] = {"fuzzfail8", function(...)
  local _ = _,_
  _.n0,_,_,_,_,_,_,_,_._,_,_,_[...],_,_,_ = nil
  _,n0,_,_,_,_,_,_,_,_,l0,_,_,_,_ = nil
  function _()
  end
  _._,_,_,_,_,_,_,_,_,_,_[...],_,n0[l0],_ = nil
  _[...],_,_,_,_,_,_,_,_()[_],_,_,_,_,_ = _(),...
end}

F[#F + 1] = {"fuzzfail9", function()
  local _ = bit32.bor
  local x = _(_(_,_),_(_,_),_(-16834560,_),_(_(- _,-2130706432)),- _),_(_(_,_),_(-16834560,-2130706432))
end}

F[#F + 1] = {"fuzzfail10", function()
  local _
  _ = false,_ and _ or _
  _ = not _
  l0,_[l0] = not _
end}

F[#F + 1] = {"fuzzfail11", function(x, ...)
  return bit32.arshift(bit32.bnot(x),(...))
end}

F[#F + 1] = {"fuzzfail12", function()
  _,_,_,_,_,_,_,_ = not _, not _, not _, not _, not _, not _, not _, not _
end}

F[#F + 1] = {"fuzzfail13", function()
  _,_,_,_,_,_,_,_,_,_,_,_,_,_,_,_ = not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _, not _
end}

F[#F + 1] = {"fuzzfail14", function()
  for l0=771751936,_ do
    for l0=771751936,0 do
      while 538970624 do
      end
    end
  end
end}

F[#F + 1] = {"fuzzfail15", function()
  local a
  if a then
    repeat until a
  else
    local b = tostring(a) .. ""
    a = nil
  end
end}

F[#F + 1] = {"fuzzfail16", function()
  _ = {[{[2]=77,_=_,[2]=_,}]=not _,}
  _ = {77,[2]=11008,[2]=_,[0]=_,}
end}

F[#F + 1] = {"fuzzfail17", function()
  return bit32.extract(1293942816,1293942816)
end}

F[#F + 1] = {"fuzzfail18", function()
  return bit32.extract(7890276,0)
end}

F[#F + 1] = {"fuzzfail19", function()
  local _ = 2
  _ = _ + _
  _ = _,_ >= _,{_ >= _,_ >= _,_(),}

  local _ = 2
  do
    _ = assert({n0=_,_,n0=_,}),{_={_[_()],},_,}
  end
end}

F[#F + 1] = {"fuzzfail20", function()
  assert(true)
  assert(false,(_),true)
  _ = nil
end}

F[#F + 1] = {"fuzzfail21", function(...)
  local _ = assert,_
  if _ then else return _ / _ end
  _(_)
  _(_,_)
  assert(...,_)
  _((not _),_)
  _(true,_ / _)
  _(_,_())
  return _
end}

F[#F + 1] = {"fuzzfail22", function(...)
  local _ = {false,},true,...,l0
  while _ do
  _ = true,{table.unpack(0,_),},l0
  _.n126 = nil
  _ = {not _,_=not _,n0=_,_,n0=not _,},_ < _
  return _ > _
  end
  return '""'
end}

F[#F + 1] = {"fuzzfail23", function(...)
  local _ = {false,},_,...,l0
  while _ do
  _ = true,{table.unpack(_),},l0
  _ = {{[_]=nil,_=not _,_,true,_=nil,},not _,not _,_,bxor=- _,}
  do end
  break
  end
  do end
  local _ = _,true
  do end
  local _ = _,true
end}

F[#F + 1] = {"fuzzfail24", function(...)
  local _ = l4
  repeat
  local function l0()
  end
  until (...)[_][_]:n16((_),_,l4,bit32.btest(0,_,_,_) / bit32.btest(0,_,_,_)(_,_,_,0,((_)),_))
  do end
end}

F[#F + 1] = {"fuzzfail25", function(...)
  local _ = fill
  while {[_ + _]={[bit32.bxor(65535,65535,_)]=bit32.bxor(-1610607103,65535,65535,_),},_=bit32.bxor(-1610607103,65535,65535,_),[538973697]=_,[_]=_,} do
  end
end}

F[#F + 1] = {"fuzzfail27", function(...)
  for _ = 1,67 do
    assert(_, _ .. _ or _, {x=_ .. _ // _ .. _ or _ .. _,})
  end
end}

F[#F + 1] = {"fuzzfail28", function(...)
  _,_.n0,_,_,_[_ // _],_[_ + _ % _],_,_,_,_,l255,_,_,_,_,_,_,_,_,_[_],_,_,_ = table.insert("")
  _,_.n0,_,_,_[_ // _],_[_ + _ % _],_,_,_,_,l255,_,_,_,_,_,_,_,_,_[_],_,_,_ = table.insert("")
end}

F[#F + 1] = {"fuzzfail30", function(a4, a5, a6)
  for v7 = 0, 4 do
    local v10 = v9 .. v9
    array = v10
    local v11 = not v10
    local v12 = v10 % v10
    v9 = self
  end
end}

F[#F + 1] = {"fuzzfail31", function()
  for _, v in next, {} do end
  bit32.bnot(1e308)
  bit32.arshift(1e308, 1e308)
end}

F[#F + 1] = {"arraySizeInv1", function()
  local t = {1, 2, nil, nil, nil, nil, nil, nil, nil, true}

  table.insert(t, 3)

  return t[10]
end}

F[#F + 1] = {"arraySizeInv2", function()
  local t = {1, 2, nil, nil, nil, nil, nil, nil, nil, true}

  local u = {a = t}
  table.insert(u.a, 3) -- aliased modifiction of 't' register through other value

  return t[10]
end}

F[#F + 1] = {"nilInvalidatesSlot", function()
  local function tabs()
    local t = { x=1, y=2, z=3 }
    setmetatable(t, { __index = function(t, k) return 42 end })
    return t, t
  end

  local t1, t2 = tabs()

  for i=1,2 do
    local a = t1.x
    t2.x = nil
    local b = t1.x
    t2.x = 1
    assert(a == 1 and b == 42)
  end
end}

F[#F + 1] = {"arraySizeOpt1", function(a)
  a[1] = a[1] + 2
  a[1] = a[1] * 3

  table.insert(a, 3)
  table.insert(a, 4)
  table.insert(a, 5)
  table.insert(a, 6)

  a[1] = a[1] + 4
  a[1] = a[1] * 5

  return a[1] + a[5]
end}

F[#F + 1] = {"arraySizeOpt2", function(a, i)
  a[i] = a[i] + 2
  a[i] = a[i] * 3

  table.insert(a, 3)
  table.insert(a, 4)
  table.insert(a, 5)
  table.insert(a, 6)

  a[i] = a[i] + 4
  a[i] = a[i] * 5

  return a[i] + a[5]
end}

F[#F + 1] = {"deadLoopBody", function(n)
  local r = 0
  if n and false then
    for i = 1, n do
      r = r + 1
    end
  end
  return r
end}

F[#F + 1] = {"arrayIndexingSpecialNumbers1", function(a, b, c)
  local arr = table.create(100000)
  arr[a] = 9
  arr[b-1] = 80
  arr[b] = 700
  arr[b+1] = 6000
  arr[c-1] = 50000
  arr[c] = 400000
  arr[c+1] = 3000000

  return arr[1] + arr[255] + arr[256] + arr[257] + arr[65535] + arr[65536] + arr[65537]
end}

F[#F + 1] = {"loopIteratorProtocol", function(a, t)
  local sum = 0

  do
    local a, b, c, d, e, f, g = {}, {}, {}, {}, {}, {}, {}
  end

  for k, v in ipairs(t) do
    if k == 10 then sum = sum + math.abs('-8') end

    sum = sum + k
  end

  return sum
end}

F[#F + 1] = {"deadStoreChecks1", function()
  local a = 1.0
  local b = 0.0

  local function update()
    b = b + a
    for i = 1, 100 do tostring(tostring(b) .. " is ") end
  end

  update()
  a = 10
  update()
  a = 100
  update()

  return b
end}

F[#F + 1] = {"extramath1", function(a)
  return type(math.sign(a))
end}

F[#F + 1] = {"extramath2", function(a)
  return type(math.modf(a))
end}

F[#F + 1] = {"extramath3", function(a)
  local b, c = math.modf(a)
  return type(c)
end}

F[#F + 1] = {"guard1", function(a)
  local c = 0
  if type(a) == "number" then
    c = a * 2
  end
  return c
end}

F[#F + 1] = {"guard2", function(a)
  local c = 0
  if type(a) ~= "number" then
    c = 4
  end
  return c
end}

F[#F + 1] = {"guard3", function(a)
  local c = 0
  if type(a) == "number" then
    c = a * 2
  end
  return c
end}

F[#F + 1] = {"guard4", function(a)
  local c = 0
  if type(a) ~= "number" then
    c = 4
  end
  return c
end}

F[#F + 1] = {"constantReload", function()
    local function late_fn()
        return "RESULT"
    end

    local t = {
        k000 = 0.5, k001 = 1.5, k002 = 2.5, k003 = 3.5, k004 = 4.5, k005 = 5.5, k006 = 6.5, k007 = 7.5,
        k008 = 8.5, k009 = 9.5, k010 = 10.5, k011 = 11.5, k012 = 12.5, k013 = 13.5, k014 = 14.5, k015 = 15.5,
        k016 = 16.5, k017 = 17.5, k018 = 18.5, k019 = 19.5, k020 = 20.5, k021 = 21.5, k022 = 22.5, k023 = 23.5,
        k024 = 24.5, k025 = 25.5, k026 = 26.5, k027 = 27.5, k028 = 28.5, k029 = 29.5, k030 = 30.5, k031 = 31.5,
        k032 = 32.5, k033 = 33.5, k034 = 34.5, k035 = 35.5, k036 = 36.5, k037 = 37.5, k038 = 38.5, k039 = 39.5,
        k040 = 40.5, k041 = 41.5, k042 = 42.5, k043 = 43.5, k044 = 44.5, k045 = 45.5, k046 = 46.5, k047 = 47.5,
        k048 = 48.5, k049 = 49.5, k050 = 50.5, k051 = 51.5, k052 = 52.5, k053 = 53.5, k054 = 54.5, k055 = 55.5,
        k056 = 56.5, k057 = 57.5, k058 = 58.5, k059 = 59.5, k060 = 60.5, k061 = 61.5, k062 = 62.5, k063 = 63.5,
        k064 = 64.5, k065 = 65.5, k066 = 66.5, k067 = 67.5, k068 = 68.5, k069 = 69.5, k070 = 70.5, k071 = 71.5,
        k072 = 72.5, k073 = 73.5, k074 = 74.5, k075 = 75.5, k076 = 76.5, k077 = 77.5, k078 = 78.5, k079 = 79.5,
        k080 = 80.5, k081 = 81.5, k082 = 82.5, k083 = 83.5, k084 = 84.5, k085 = 85.5, k086 = 86.5, k087 = 87.5,
        k088 = 88.5, k089 = 89.5, k090 = 90.5, k091 = 91.5, k092 = 92.5, k093 = 93.5, k094 = 94.5, k095 = 95.5,
        k096 = 96.5, k097 = 97.5, k098 = 98.5, k099 = 99.5, k100 = 100.5, k101 = 101.5, k102 = 102.5, k103 = 103.5,
        k104 = 104.5, k105 = 105.5, k106 = 106.5, k107 = 107.5, k108 = 108.5, k109 = 109.5, k110 = 110.5, k111 = 111.5,
        k112 = 112.5, k113 = 113.5, k114 = 114.5, k115 = 115.5, k116 = 116.5, k117 = 117.5, k118 = 118.5, k119 = 119.5,
        k120 = 120.5, k121 = 121.5, k122 = 122.5, k123 = 123.5, k124 = 124.5, k125 = 125.5, k126 = 126.5, k127 = 127.5,
    }

    local first = {}
    late_fn()
    local dead = { x = 1 }
    local arr = { SomeGlobal }
    dead = arr

    assert(dead[1] == nil)
    assert(t.k000 == 0.5)
    assert(t.k127 == 127.5)
end}
F[#F + 1] = {"forcedregisterspill", function(x, y, z)
  local c1, c2, c3, c4, c5, c6, c7, c8, c9, c10 = (x + 1), (x + 2), (x + 3), (x + 4), (x + 5), (x + 6), (x + 7), (x + 8), (x + 9), (x + 10)
  local d1, d2, d3, d4, d5, d6, d7, d8, d9, d10 = (y + 1), (y + 2), (y + 3), (y + 4), (y + 5), (y + 6), (y + 7), (y + 8), (y + 9), (y + 10)
  local e1, e2, e3, e4, e5, e6, e7, e8, e9, e10 = (z * 1), (z * 2), (z * 3), (z * 4), (z * 5), (z * 6), (z * 7), (z * 8), (z * 9), (z * 10)
  local t = {c1 + c2 + c3 + c4 + c5 + c6 + c7 + c8 + c9 + c10 + (x + 1), d1 + d2 + d3 + d4 + d5 + d6 + d7 + d8 + d9 + d10 + (y + 1), e1 + e2 + e3 + e4 + e5 + e6 + e7 + e8 + e9 + e10 + (z * 1)}
  return c1 + c2 + c3 + c4 + c5 + c6 + c7 + c8 + c9 + c10, d1 + d2 + d3 + d4 + d5 + d6 + d7 + d8 + d9 + d10, e1 + e2 + e3 + e4 + e5 + e6 + e7 + e8 + e9 + e10, t[1], t[2], t[3]
end}

local args = {{}, {1}, {{1}, 1}, {2, 20, 10}, {0xffff0000, 8}, {next, {5}}, {"42"}, {1, 256, 65536}, {0, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}}, {5}, {2.5, 1.5, -0.5}, {{1.5}, 1}}
for q, f in ipairs(F) do
  for w, a in ipairs(args) do
    if f[1] ~= "fuzzfail3" or w == 1 then   -- (it overflows the stack)
      local r, a = {}, a
      for i = 1, f[1] == "fuzzfail3" and 1 or 4 do
        _, n0, l0, l4, l255, x, y = nil
        if type(a[1]) == "table" then a = {{table.unpack(a[1])}, a[2]} end
        r[i] = L.strip(L.show(pcall(f[2], table.unpack(a, 1, 3))))
      end
      print(f[1], L.show(table.unpack(a)), r[1], r[4] ~= r[1] and r[4] or "")
    end
  end
end
