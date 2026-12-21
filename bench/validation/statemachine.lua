-- A table-driven protocol state machine: a TCP-like connection lifecycle
-- (states and transitions as nested tables keyed by strings, guards and
-- actions as callbacks) run over many concurrent sessions fed by a
-- generated event stream, with per-state and per-transition counters.

local N = tonumber(arg and arg[1]) or 850000  -- number of events

local format, concat, sort = string.format, table.concat, table.sort

local seed = 99991
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- machine

local counters = { transitions = {}, entered = {}, ignored = 0, rejected = 0,
                   bytes_in = 0, bytes_out = 0, retries = 0, timeouts = 0 }

local function count(tbl, key)
  tbl[key] = (tbl[key] or 0) + 1
end

local function has_credit(s, ev) return s.window > 0 end
local function under_retry_limit(s) return s.retries < 3 end

local actions = {}
function actions.send_syn(s) s.seq = (s.seq + 1) % 65536 end
function actions.send_ack(s, ev) s.ack = (ev.seq or 0) + 1 end
function actions.established(s) s.window = 8; s.retries = 0 end
function actions.deliver(s, ev)
  s.received = s.received + ev.size
  counters.bytes_in = counters.bytes_in + ev.size
  s.window = s.window - 1
end
function actions.transmit(s, ev)
  s.sent = s.sent + ev.size
  counters.bytes_out = counters.bytes_out + ev.size
  s.seq = (s.seq + ev.size) % 65536
end
function actions.window_update(s, ev) s.window = s.window + (ev.credit or 1) end
function actions.retry(s)
  s.retries = s.retries + 1
  counters.retries = counters.retries + 1
end
function actions.timeout(s) counters.timeouts = counters.timeouts + 1 end
function actions.reset(s) s.window, s.retries = 0, 0 end

-- transitions[state][event] = { to = ..., guard = ..., action = ... }
-- or a list of such alternatives tried in order
local machine = {
  initial = "CLOSED",
  states = {
    CLOSED = {
      open    = { to = "SYN_SENT", action = actions.send_syn },
      listen  = { to = "LISTEN" },
    },
    LISTEN = {
      syn     = { to = "SYN_RCVD", action = actions.send_ack },
      close   = { to = "CLOSED" },
    },
    SYN_SENT = {
      synack  = { to = "ESTABLISHED", action = actions.established },
      timer   = {
        { to = "SYN_SENT", guard = under_retry_limit, action = actions.retry },
        { to = "CLOSED", action = actions.timeout },
      },
      close   = { to = "CLOSED" },
    },
    SYN_RCVD = {
      ack     = { to = "ESTABLISHED", action = actions.established },
      rst     = { to = "LISTEN", action = actions.reset },
      timer   = { to = "CLOSED", action = actions.timeout },
    },
    ESTABLISHED = {
      data    = {
        { to = "ESTABLISHED", guard = has_credit, action = actions.deliver },
        { to = "ESTABLISHED", action = actions.retry },
      },
      send    = { to = "ESTABLISHED", action = actions.transmit },
      credit  = { to = "ESTABLISHED", action = actions.window_update },
      fin     = { to = "CLOSE_WAIT", action = actions.send_ack },
      close   = { to = "FIN_WAIT_1" },
      rst     = { to = "CLOSED", action = actions.reset },
    },
    FIN_WAIT_1 = {
      ack     = { to = "FIN_WAIT_2" },
      fin     = { to = "CLOSING", action = actions.send_ack },
      data    = { to = "FIN_WAIT_1", action = actions.deliver },
    },
    FIN_WAIT_2 = {
      fin     = { to = "TIME_WAIT", action = actions.send_ack },
      data    = { to = "FIN_WAIT_2", action = actions.deliver },
    },
    CLOSING = {
      ack     = { to = "TIME_WAIT" },
    },
    TIME_WAIT = {
      timer   = { to = "CLOSED" },
    },
    CLOSE_WAIT = {
      close   = { to = "LAST_ACK" },
      send    = { to = "CLOSE_WAIT", action = actions.transmit },
    },
    LAST_ACK = {
      ack     = { to = "CLOSED" },
      timer   = { to = "CLOSED", action = actions.timeout },
    },
  },
  on_enter = {
    CLOSED = function(s) s.closed_count = s.closed_count + 1 end,
    ESTABLISHED = function(s) s.connections = s.connections + 1 end,
  },
}

-- validate the transition table once: every target must be a state
for name, transitions in pairs(machine.states) do
  for ev, t in pairs(transitions) do
    local alts = t.to and { t } or t
    for _, alt in ipairs(alts) do
      assert(machine.states[alt.to], name .. "/" .. ev .. " -> unknown state " .. tostring(alt.to))
    end
  end
end

local function new_session(id)
  return { id = id, state = machine.initial, seq = id % 1000, ack = 0, window = 0,
           retries = 0, received = 0, sent = 0, closed_count = 0, connections = 0,
           history = {} }
end

local function fire(s, ev)
  local transitions = machine.states[s.state]
  local t = transitions[ev.name]
  if not t then
    counters.ignored = counters.ignored + 1
    return false
  end
  if not t.to then
    -- a list of guarded alternatives
    local chosen
    for i = 1, #t do
      local alt = t[i]
      if not alt.guard or alt.guard(s, ev) then
        chosen = alt
        break
      end
    end
    if not chosen then
      counters.rejected = counters.rejected + 1
      return false
    end
    t = chosen
  elseif t.guard and not t.guard(s, ev) then
    counters.rejected = counters.rejected + 1
    return false
  end
  local from = s.state
  if t.action then t.action(s, ev) end
  s.state = t.to
  count(counters.transitions, from .. "->" .. t.to)
  if from ~= t.to then
    count(counters.entered, t.to)
    local hook = machine.on_enter[t.to]
    if hook then hook(s) end
    local h = s.history
    h[#h + 1] = t.to
    if #h > 8 then table.remove(h, 1) end
  end
  return true
end

---------------------------------------------------------------- event stream

-- events likely in each state, so sessions make progress; plus noise
local likely = {
  CLOSED = { "open", "open", "listen" },
  LISTEN = { "syn", "syn", "close" },
  SYN_SENT = { "synack", "synack", "timer" },
  SYN_RCVD = { "ack", "ack", "rst", "timer" },
  ESTABLISHED = { "data", "data", "send", "send", "credit", "data", "send", "fin", "close", "rst" },
  FIN_WAIT_1 = { "ack", "fin", "data" },
  FIN_WAIT_2 = { "fin", "data" },
  CLOSING = { "ack" },
  TIME_WAIT = { "timer" },
  CLOSE_WAIT = { "send", "close" },
  LAST_ACK = { "ack", "timer" },
}
local all_events = { "open", "listen", "syn", "synack", "ack", "rst", "timer",
                     "data", "send", "credit", "fin", "close" }

local sessions = {}
local NSESS = 64
for i = 1, NSESS do sessions[i] = new_session(i) end

local accepted = 0
for _ = 1, N do
  local s = sessions[rand(NSESS) + 1]
  local name
  if rand(10) == 0 then
    name = all_events[rand(#all_events) + 1]
  else
    local l = likely[s.state]
    name = l[rand(#l) + 1]
  end
  local ev = { name = name, size = 1 + rand(1400), seq = rand(65536), credit = 1 + rand(4) }
  if fire(s, ev) then accepted = accepted + 1 end
end

---------------------------------------------------------------- summary

local total_conn, total_closed, recv, sent, hist = 0, 0, 0, 0, 0
local by_state = {}
for _, s in ipairs(sessions) do
  total_conn = total_conn + s.connections
  total_closed = total_closed + s.closed_count
  recv = recv + s.received
  sent = sent + s.sent
  count(by_state, s.state)
  for i, st in ipairs(s.history) do hist = hist + i * #st end
end
assert(recv == counters.bytes_in and sent == counters.bytes_out, "byte counters disagree")
assert(accepted + counters.ignored + counters.rejected == N, "event accounting broken")

local keys = {}
for k in pairs(counters.transitions) do keys[#keys + 1] = k end
sort(keys)
local tsum = 0
for i, k in ipairs(keys) do tsum = tsum + i * counters.transitions[k] end

print(format("statemachine events=%d accepted=%d ignored=%d rejected=%d kinds=%d tsum=%d conns=%d closed=%d established_now=%d retries=%d timeouts=%d in=%d out=%d hist=%d",
  N, accepted, counters.ignored, counters.rejected, #keys, tsum, total_conn,
  total_closed, by_state.ESTABLISHED or 0, counters.retries, counters.timeouts,
  recv, sent, hist))
