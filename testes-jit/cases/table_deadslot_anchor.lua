-- A set into a key that is present with no value (assigned nil before)
-- and no __newindex completes in luaV_finishset, which anchors the table
-- at L->top (= ci->top of the frame doing the set) before luaH_finishset.
-- That slot is dead, but a frame that later covers it (here the caller,
-- whose dead temporaries debug.getlocal shows from an __index function)
-- sees the table.  A nil value is luaH_psetshortstr's "nothing to do":
-- no anchor.  SETFIELD, SETFIELD with a constant, SETTABUP (a global);
-- each body fills its registers with sentinels first; run by run.sh
-- dead temporaries only show in a run without debug information, where a region
-- stores them (no slot has a name there)
collectgarbage("incremental")  -- (when the collector runs changes dead slots)
local STRIPPED = debug.getinfo(1, "l").currentline < 0
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local trig = setmetatable({}, {__index = function (t, k)
  local out = {}
  for i = 1, 12 do
    local n, v = debug.getlocal(2, i)
    if not n then break end
    if n ~= "(temporary)" or STRIPPED then
      out[#out + 1] = n .. "=" .. (type(v) == "string" and v or
                                   type(v) == "number" and tostring(v) or
                                   type(v))
    end
  end
  return table.concat(out, " ")
end})

local function setr (x, v) x.f = nil; x.f = v end
local function setk (x) x.f = nil; x.f = 1 end
local function setnil (x) x.f = nil; x.f = nil end
local function setnew (x, v) x.f = nil; x.g = v end
local function setglob (v) _ENV.Gdead = nil; Gdead = v end
local function setmt (x, v) x.f = nil; x.f = v end

local setters = {
  {"reg", setr}, {"k", setk}, {"nil", setnil}, {"new", setnew},
  {"glob", setglob}, {"mt", setmt},
}
for _, s in ipairs(setters) do
  local name, fn = s[1], s[2]
  local f = function (it)
    local t = name == "mt" and setmetatable({f = 0}, {__index = {}})
                            or {f = 0}
    do local a, b, c, d, e, f, g, h = "S1", "S2", "S3", "S4", "S5", "S6",
                                      "S7", "S8" end
    if name == "glob" then fn(it) else fn(t, it) end
    local s = trig.x
    return s, t.f
  end
  case("deadanchor." .. name, f)
end
if not STRIPPED then load(string.dump(loadfile(arg[0]), true))() end
