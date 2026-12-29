-- The Target debuff data type's sources: the seconds left of a DoT or debuff
-- the player put on their target, over its length, with the target's details
-- (target-debuffs tracker). Other effects read the number shown on them (target-effects).

local targetDebuffCatalogue = require("GameData/Catalogues/target-debuff-catalogue")
local targetDebuffs = require("GameData/Trackers/target-debuffs")
local targetEffects = require("GameData/Trackers/target-effects")
local targetInfo = require("GameData/Trackers/target-info")
local buffs = require("Auras/Registries/Sources/buffs")
local buffCatalogue = require("GameData/Catalogues/buff-catalogue")

local targetDebuffSources = {}

-- Timed from an ability's use or a hex spell's cast, or (Other) only seen
-- on the target info panel.
local TARGET_ABILITIES, TARGET_HEXES, TARGET_OTHER = "abilities", "hexes", "other"

---@type DataCategory[] The type's categories, in the picker's order.
targetDebuffSources.CATEGORIES = {
    { id = TARGET_ABILITIES, label = "Abilities" },
    { id = TARGET_HEXES, label = "Hexes" },
    { id = TARGET_OTHER, label = "Other" },
}

local TARGET_DEBUFF_ID_PREFIX = "target_debuff_"

---@type table<TextInfo, TextInfo> The target's details to a copy that also says the values are percentages, made once per details table.
local percentInfos = setmetatable({}, { __mode = "k" })

--- The target's details, saying the values are percentages (see
--- TextInfo.isPercent). The same copy is returned until the details change:
--- displays redraw whenever they're given a different details table, so a
--- new copy each frame would redraw them every frame.
---@param info TextInfo
---@return TextInfo
local function withPercent(info)
    local copy = percentInfos[info]
    if copy == nil then
        copy = { isPercent = true }

        for field, value in pairs(info) do
            copy[field] = value
        end

        percentInfos[info] = copy
    end

    return copy
end

--- A target debuff's details, with its target's for the target fields.
---@param name string
---@param icon integer
---@param isPercent boolean? Its values are percentages (see TextInfo.isPercent).
---@return string name
---@return integer icon
---@return nil object
---@return nil ammo
---@return TextInfo target
local function targetDebuffDetails(name, icon, isPercent)
    local object, ammo = nil, nil
    local info = targetInfo.Details()
    if isPercent then
        info = withPercent(info)
    end

    return name, icon, object, ammo, info
end

--- Builds a source per entry in the target debuff catalogue: its timed
--- abilities and hexes, then the others.
---@return DataSource[]
function targetDebuffSources.Build()
    local sources = {}
    for _, entry in ipairs(targetDebuffCatalogue.ENTRIES) do
        sources[#sources + 1] = {
            id = TARGET_DEBUFF_ID_PREFIX .. entry.key,
            type = "targetDebuff",
            category = entry.spell ~= nil and TARGET_HEXES or TARGET_ABILITIES,
            label = entry.name,
            colour = buffs.DEBUFF_COLOUR,
            icon = entry.icon,
            smooth = true,
            timed = true,
            state = "active",
            read = function() return targetDebuffs.Read(entry) end,
            hasTarget = true,
            -- $target: the name of the target it shows the run of.
            details = function() return targetDebuffDetails(entry.name, entry.icon) end,
        }
    end

    for _, entry in ipairs(targetDebuffCatalogue.OTHER) do
        sources[#sources + 1] = {
            id = TARGET_DEBUFF_ID_PREFIX .. entry.key,
            type = "targetDebuff",
            category = TARGET_OTHER,
            label = entry.name,
            colour = buffs.DEBUFF_COLOUR,
            icon = entry.icon,
            -- No duration, so no swipe, as for a toggled buff with a count.
            onOff = true,
            hasStacks = true,
            state = "active",
            read = function() return targetEffects.Read(entry) end,
            hasTarget = true,
            details = function() return targetDebuffDetails(entry.name, entry.icon, entry.isPercent) end,
            movedFrom = entry.buffStruct and { buffCatalogue.SourceID(entry.buffStruct) } or nil,
        }
    end

    return sources
end

return targetDebuffSources
