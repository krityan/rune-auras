-- Items that are one item in several forms: "Soulbound lantern" and its
-- augmented, dyed, ornamented, uncharged and broken versions. Picking the
-- base item in the Load tab's Item equipped covers them all. Listed offline
-- in item-variant-data.lua, as no item config param links them; items added
-- to the game since it was made aren't listed.

local FAMILIES = require("GameData/Catalogues/item-variant-data")

local itemVariants = {}

---@class ItemFamily
---@field bases integer[] The item's ids, lowest first: several are one item in states its name doesn't show (new and used).
---@field variants integer[] Its other forms' ids.

---@type table<integer, ItemFamily>? Every listed item's id to its family, made on first use.
local familyOf = nil
---@type table<integer, boolean>? Every base's id, made with familyOf.
local isBase = nil

--- Indexes the families by their members' ids, on first use.
local function index()
    if familyOf ~= nil then
        return
    end

    familyOf, isBase = {}, {}

    for _, family in ipairs(FAMILIES) do
        for _, itemID in ipairs(family.bases) do
            familyOf[itemID], isBase[itemID] = family, true
        end

        for _, itemID in ipairs(family.variants) do
            familyOf[itemID] = family
        end
    end
end

--- An item's family, if it's a base that has variants.
---@param itemID integer
---@return ItemFamily?
function itemVariants.FamilyOfBase(itemID)
    index()
    return isBase[itemID] and familyOf[itemID] or nil
end

--- The item a picker lists in place of this one: a family's first base for
--- any of its bases, which all cover the same items; anything else itself.
---@param itemID integer
---@return integer
function itemVariants.ListedID(itemID)
    local family = itemVariants.FamilyOfBase(itemID)
    return family ~= nil and family.bases[1] or itemID
end

--- Whether picking an item covers one worn: it's the same item, or the one
--- picked is a base and the one worn is in its family.
---@param pickedID integer
---@param wornID integer?
---@return boolean
function itemVariants.Covers(pickedID, wornID)
    if wornID == nil then
        return false
    end

    if pickedID == wornID then
        return true
    end

    local family = itemVariants.FamilyOfBase(pickedID)
    return family ~= nil and familyOf[wornID] == family
end

return itemVariants
