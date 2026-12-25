--@ other small=104
-- A four-player trick-taking card game with trumps and bidding. Players of
-- different temper inherit from one class; many deals are scored and compared.

local DEALS = tonumber(arg and arg[1]) or 5000

local SUITS, RANKS = { "C", "D", "H", "S" }, { "2", "3", "4", "5", "6", "7", "8", "9", "T", "J", "Q", "K", "A" }

local Deck = {}
Deck.__index = Deck
function Deck.new(seed)
  local d = setmetatable({ cards = {}, state = seed }, Deck)
  for _, suit in ipairs(SUITS) do
    for value, rank in ipairs(RANKS) do
      table.insert(d.cards, { suit = suit, rank = rank, value = value + 1 })
    end
  end
  return d
end
function Deck:random(n)
  self.state = (self.state * 16807) % 2147483647
  return self.state % n + 1
end
function Deck:shuffle()
  local c = self.cards
  for i = #c, 2, -1 do
    local j = self:random(i)
    c[i], c[j] = c[j], c[i]
  end
end

local function cardOrder(a, b)
  if a.suit ~= b.suit then return a.suit < b.suit end
  return a.value > b.value
end

local function beats(card, best, trump)
  if card.suit == best.suit then return card.value > best.value end
  return card.suit == trump
end

local Player = {}
Player.__index = Player
function Player.new(class, name)
  return setmetatable({ name = name, score = 0, hand = {}, made = 0 }, class)
end
function Player:receive(hand)
  table.sort(hand, cardOrder)
  self.hand, self.tricks = hand, 0
end
function Player:legal(lead)
  if not lead then return self.hand end
  local same = {}
  for _, c in ipairs(self.hand) do
    if c.suit == lead then same[#same + 1] = c end
  end
  return #same > 0 and same or self.hand
end
function Player:count(suit)
  local n = 0
  for _, c in ipairs(self.hand) do if c.suit == suit then n = n + 1 end end
  return n
end
function Player:bid(trump)
  local expected = 0
  for _, c in ipairs(self.hand) do
    if c.value == 14 then expected = expected + 1
    elseif c.value >= 12 and self:count(c.suit) >= 3 then expected = expected + 0.5
    elseif c.suit == trump and c.value > 8 then expected = expected + 0.5 end
  end
  return math.floor(expected + 0.5)
end
function Player:discard(card)
  for i, c in ipairs(self.hand) do
    if c == card then return table.remove(self.hand, i) end
  end
  error(self.name .. " does not hold " .. card.rank .. card.suit)
end
function Player:choose(table_, trump, lead) error("must be overridden") end

local function extreme(cards, better)
  local pick = cards[1]
  for i = 2, #cards do if better(cards[i], pick) then pick = cards[i] end end
  return pick
end
local function lower(a, b) return a.value < b.value end
local function higher(a, b) return a.value > b.value end

local function subclass(base)
  local c = setmetatable({}, { __index = base })
  c.__index = c
  return c
end

-- always plays the strongest legal card
local Bold = subclass(Player)
function Bold:choose(played, trump, lead) return extreme(self:legal(lead), higher) end
function Bold:bid(trump) return Player.bid(self, trump) + 1 end

-- wins as cheaply as possible, otherwise throws the lowest card
local Careful = subclass(Player)
function Careful:choose(played, trump, lead)
  local options = self:legal(lead)
  if not lead then return extreme(options, higher) end
  local best = played[1].card
  for i = 2, #played do
    if beats(played[i].card, best, trump) then best = played[i].card end
  end
  local winners = {}
  for _, c in ipairs(options) do if beats(c, best, trump) then winners[#winners + 1] = c end end
  return extreme(#winners > 0 and winners or options, lower)
end

-- like Careful, but stops taking tricks when the bid is met
local Exact = subclass(Careful)
function Exact:choose(played, trump, lead)
  if self.tricks < self.target then return Careful.choose(self, played, trump, lead) end
  return extreme(self:legal(lead), lower)
end

local function playTrick(players, leader, trump)
  local played, lead = {}, nil
  for k = 0, 3 do
    local p = players[(leader + k - 1) % 4 + 1]
    local card = p:discard(p:choose(played, trump, lead))
    lead = lead or card.suit
    played[#played + 1] = { card = card, seat = (leader + k - 1) % 4 + 1 }
  end
  local best = played[1]
  for i = 2, 4 do if beats(played[i].card, best.card, trump) then best = played[i] end end
  players[best.seat].tricks = players[best.seat].tricks + 1
  return best.seat, best.card
end

local function settle(p)
  if p.tricks == p.target then
    p.score = p.score + 10 + 3 * p.target
    p.made = p.made + 1
  elseif p.tricks > p.target then
    p.score = p.score + p.target
  else
    p.score = p.score - 2 * (p.target - p.tricks)
  end
end

local deck = Deck.new(1234567)
local players = { Player.new(Bold, "Bruno"), Player.new(Careful, "Carla"), Player.new(Exact, "Emil"), Player.new(Careful, "Dora") }
local hash, trumpWins = 0, 0
for deal = 1, DEALS do
  deck:shuffle()
  for i, p in ipairs(players) do
    local hand = {}
    for k = i, 52, 4 do hand[#hand + 1] = deck.cards[k] end
    p:receive(hand)
  end
  local trump = SUITS[deal % 4 + 1]
  for _, p in ipairs(players) do p.target = p:bid(trump) end
  local leader = deal % 4 + 1
  for _ = 1, 13 do
    local card
    leader, card = playTrick(players, leader, trump)
    if card.suit == trump then trumpWins = trumpWins + 1 end
    hash = (hash * 53 + leader * 16 + card.value) % 1000000007
  end
  for _, p in ipairs(players) do settle(p) end
end

local ok = pcall(players[1].discard, players[1], deck.cards[1])
table.sort(players, function(a, b) return a.score > b.score end)
for _, p in ipairs(players) do print(string.format("%-6s %6d points, bid made %d times", p.name, p.score, p.made)) end
print(string.format("deals %d trump tricks %d empty discard %s hash %d", DEALS, trumpWins, ok and "allowed" or "refused", hash))
