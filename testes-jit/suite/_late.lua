-- Hot loops in which something changes late.  A JIT compiles a loop for what it
-- saw; here every loop body meets every event, once in the middle of the loop
-- and once between two calls:
--   late(bodies, events, setup)
-- bodies: pieces of code that add to 'r' (a list) or change the variables;
-- events: name -> code, run at one iteration; setup: declarations of the
-- variables of both, local to the function around the loop.
-- The variables are upvalues of the loop there, and its locals in a third run.
-- One line per pair: a hash of all values, and the last ones.
local L = dofile "../_lib.lua"
local function hash(r)
  local h = 5381
  for i = 1, #r do local s = r[i]; for k = 1, #s do h = (h * 33 ~ s:byte(k)) & 0xffffffffffff end end
  return h
end
-- f's results as text; what an event did to strings and hooks stays between
-- calls but not here
local meta = debug.getmetatable ""
local function call(state, f, ...)
  debug.setmetatable("", state.meta)
  local t = table.pack(pcall(f, ...))
  debug.sethook()
  state.meta = debug.getmetatable ""
  debug.setmetatable("", meta)
  return L.strip(L.show(table.unpack(t, 1, t.n)))
end
return function(bodies, events, setup)
  local names = {}
  for k in pairs(events) do names[#names + 1] = k end
  table.sort(names)
  for _, body in ipairs(bodies) do
    for _, ev in ipairs(names) do
      -- where the event comes: in front of the body, after it, or at a mark @
      local at = body:find "@" and body or "@ " .. body
      local src = ("local L, P, EV = ...\n%s\nreturn function(from, n, r) for i = from, n do\n%s\nend return 0 end, function(i) local r = {} %s end"):format(
        setup, at:gsub("@", function() return "if i == 25 then " .. events[ev] .. " end" end), events[ev])
      local r, out = {}, {}
      local st = {}
      local f, change = load(src, "=" .. ev)(L)
      st.meta = debug.getmetatable ""
      out[1] = call(st, f, 1, 40, r)   -- it changes in this call
      out[2] = call(st, f, 30, 60, r)
      debug.setmetatable("", meta)
      f, change = load(src, "=" .. ev)(L)     -- and here between two calls
      st.meta = debug.getmetatable ""
      for _ = 1, 3 do call(st, f, 1, 20, r) end
      call(st, change, 3)
      out[3] = call(st, f, 1, 20, r)
      debug.setmetatable("", meta)
      f = load(("return function(from, n, r) %s for i = from, n do\n%s\nend end"):format(setup, at:gsub("@", function() return "if i == 25 then " .. events[ev] .. " end" end)), "=" .. ev)()
      st.meta = debug.getmetatable ""
      out[4] = call(st, f, 1, 40, r)
      debug.setmetatable("", meta)
      for k = 1, #r do r[k] = L.strip(L.show(r[k])) end
      print(body, ev, #r, hash(r), r[24], r[25], r[#r], table.concat(out, " "))
    end
  end
end
