--- A Set class.
--
--     > Set = require 'pl.Set'
--     > = Set{'one','two'} == Set{'two','one'}
--     true
--     > fruit = Set{'apple','banana','orange'}
--     > = fruit['banana']
--     true
--     > = fruit['hazelnut']
--     nil
--     > colours = Set{'red','orange','green','blue'}
--     > = fruit,colours
--     [apple,orange,banana]   [blue,green,orange,red]
--     > = fruit+colours
--     [blue,green,apple,red,orange,banana]
--     [orange]
--     > more_fruits = fruit + 'apricot'
--     > = fruit*colours
--    > =  more_fruits, fruit
--    [banana,apricot,apple,orange]	[banana,apple,orange]
--
-- Note: a Set has _no_ methods, so `myset:values()` or `myset:map()` will not
-- work. Set elements are stored as keys in the set itself, so an element named
-- `"map"` would shadow the method of that name, and `__index` would never be
-- invoked. Use the functions instead, eg. `Set.values(myset)`.
--
-- Dependencies: `pl.utils`, `pl.tablex`, `pl.class`, `pl.Map`, (`pl.List` if __tostring is used)
-- @classmod pl.Set

local tablex = require 'pl.tablex'
local utils = require 'pl.utils'
local array_tostring, concat = utils.array_tostring, table.concat
local merge,difference = tablex.merge,tablex.difference
local Map = require 'pl.Map'
local class = require 'pl.class'
local stdmt = utils.stdmt
local Set = stdmt.Set


class(Map,nil,Set)


Set.__index = nil

local function makeset (t)
    return setmetatable(t,Set)
end





function Set:_init (t)
    t = t or {}
    local mt = getmetatable(t)
    if mt == Set or mt == Map then
        for k in pairs(t) do self[k] = true end
    else
        for _,v in ipairs(t) do self[v] = true end
    end
end



function Set:__tostring ()
    return '['..concat(array_tostring(Set.values(self)),',')..']'
end





Set.values = Map.keys






function Set.map (self,fn,...)
    fn = utils.function_arg(1,fn)
    local res = {}
    for k in pairs(self) do
        res[fn(k,...)] = true
    end
    return makeset(res)
end





function Set.union (self,set)
    return merge(self,set,true)
end



local function setadd(self,other)
    local mt = getmetatable(other)
    if mt == Set or mt == Map then
        return Set.union(self,other)
    else
        local new = Set(self)
        new[other] = true
        return new
    end
end





Set.__add = setadd















function Set.intersection (self,set)
    return merge(self,set,false)
end




Set.__mul = Set.intersection





function Set.difference (self,set)
    return difference(self,set,false)
end



local function setminus (self,other)
    local mt = getmetatable(other)
    if mt == Set or mt == Map then
        return Set.difference(self,other)
    else
        local new = Set(self)
        new[other] = nil
        return new
    end
end




Set.__sub = setminus





function Set.symmetric_difference (self,set)
    return difference(self,set,true)
end




Set.__pow = Set.symmetric_difference





function Set.issubset (self,set)
    for k in pairs(self) do
        if not set[k] then return false end
    end
    return true
end




Set.__lt = Set.issubset




function Set.isempty (self)
    return next(self) == nil
end






function Set.isdisjoint (s1,s2)
    return Set.isempty(Set.intersection(s1,s2))
end





Set.len = tablex.size




Set.__len = Set.len



function Set.__eq (s1,s2)
    return Set.issubset(s1,s2) and Set.issubset(s2,s1)
end

return Set
