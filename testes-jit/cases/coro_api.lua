-- coroutine.close, status, resume and wrap from inside: closing itself below
-- pcall, metamethods, iterators and sort, errors replaced in __close; under
-- corohost.c also lua_resume, lua_closethread, lua_pcallk and lua_yieldk
local yield, create, resume, close, status, running, wrap = coroutine.yield, coroutine.create, coroutine.resume, coroutine.close, coroutine.status, coroutine.running, coroutine.wrap
local K = capi or {}
local function P(...) local t = table.pack(...) for i = 1, t.n do t[i] = type(t[i]) == "table" and "T" or type(t[i]) == "thread" and "co" or tostring(t[i]) end print(table.concat(t, " ")) end
local function C(f) return setmetatable({}, {__close = f}) end
for r = 1, 80 do
  local p = (r <= 2 or r > 78) and P or function() end
  p("main", pcall(close, (running()))); p(pcall(close)); p(status((running())), coroutine.isyieldable((running())))
  local outer; outer = create(function()
    local s = 0
    local inner = create(function() p("outer is", status(outer), pcall(close, outer)); p(resume(outer)); yield(1); for i = 1, 3 do local c <close> = C(function() yield("c", i) end); yield(i) end end)
    for i = 1, 9 do s = s + i; p(resume(inner, i)); if i == 4 then p("cl", close(inner)); p(status(inner), close(inner), resume(inner)) end end
    return s
  end)
  p(resume(outer)); p(resume(outer)); p(close(outer), close(outer))
  -- close in a __close that yielded; error replaced; error then nil
  for k = 1, 4 do
    local co = create(function() local a <close> = C(function(_, e) p("a", e); if k == 3 then error("A") end end)
      local b <close> = C(function(_, e) p("b", e); yield("in b"); if k > 1 then error(k == 4 and nil or {}) end p("b2") end)
      for i = 1, 5 do if i == 3 then if k % 2 == 0 then error("body") end return i, i + 1 end end end)
    p(k, resume(co)); p(status(co), debug.traceback(co)); if k ~= 2 then p(resume(co)) end; p(close(co)); p(status(co))
  end
  local w = wrap(function() local x <close> = C(function() p("wx"); error("in close") end); yield(1); error("we") end)
  p(w()); p(pcall(w)); p(pcall(w))
  local w2; w2 = wrap(function() return pcall(w2) end); p(w2())
  p(pcall(wrap(function() close() end))); p(pcall(wrap(function() local x <close> = C(function(_, e) p("self", e) error("z") end); pcall(close) p("not here") end)))
  -- self close below pcall, metamethod, iterator, sort
  p(resume(create(function() local x <close> = C(function() p("m") end); return setmetatable({}, {__index = function() close() end}).x end)))
  p(resume(create(function() local x <close> = C(function() p("i") end); for a in function() close() end do end end)))
  p(resume(create(function() local x <close> = C(function() p("s") end); table.sort({2, 1}, function() close() end) end)))
  p(resume(create(function() local x <close> = C(function() p("p") end); return pcall(pcall, function() local s = 0 for i = 1, 5 do s = s + i if i == 4 then close() end end end) end)))
  if K.reuse then
    local co = create(function() local a <close> = C(function() p("ra") end); for i = 1, 9 do yield(i) end end)
    for j = 1, 5 do p(K.resume(co)); p(K.reuse(co, function(x) local b <close> = C(function() p("rb", x) end); local s = 0; for i = 1, 6 do s = s + i; yield(s, x) end end, j)) end
    p(K.close(co)); p(pcall(K.resume, co))
    p(K.pcallk(function() yield(1) end)) 
    local c2 = wrap(function() return K.pcallk(function() local z <close> = C(function() yield("z"); error("Z") end); return K.callk(function() return K.yieldk(2, "y") end) end) end)
    for j = 1, 7 do p(pcall(c2, j)) end
    c2 = wrap(function() return K.tbc(C(function(_, e) yield("t", e) end), function(...) yield("b"); return ... end, 1, 2, nil) end)
    for j = 1, 4 do p(pcall(c2, j)) end
  end
end
