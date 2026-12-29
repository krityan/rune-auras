-- Data sources: the game values an aura can show, grouped by data type for the
-- editor. Owns the DataSource record and the list of sources, which each type's
-- builder in Auras/Registries/Sources makes (only this file uses them).

local abilityCatalogue = require("GameData/Catalogues/ability-catalogue")
local gameApi = require("GameData/game-api")
local player = require("Auras/Registries/Sources/player")
local familiar = require("Auras/Registries/Sources/familiar")
local target = require("Auras/Registries/Sources/target")
local cooldowns = require("Auras/Registries/Sources/cooldowns")
local specialAttacks = require("Auras/Registries/Sources/special-attacks")
local buffs = require("Auras/Registries/Sources/buffs")
local targetDebuffSources = require("Auras/Registries/Sources/target-debuffs")
local channels = require("Auras/Registries/Sources/channels")
local stalledAbilitySources = require("Auras/Registries/Sources/stalled-ability")
local extraActions = require("Auras/Registries/Sources/extra-actions")

local dataSources = {}

--- A game value an aura can show. Every source reads a current and max
--- value, so any display type can show it as a fraction.
---@class DataSource
---@field id string Stable: named after game config, so saved auras keep working.
---@field type string A data type id (see Types).
---@field label string Shown in the picker; may say more than `name` to tell sources apart.
---@field name string? What auras show as $name, when it differs from `label`.
---@field auraName string? What an aura is named when it picks this source, when `label` alone could be another type's source (see AuraName).
---@field colour integer Default fill (0xRRGGBBAA) when an aura picks this source.
---@field icon integer? Sprite id, for the Icon display.
---@field iconObject integer? An item whose icon is shown instead.
---@field iconImage string? One of our images in resources/DataSourceIcons (its name, without .png), shown instead: Details gives it where a sprite id goes (see IsImageIcon).
---@field read fun(): number?, number?, number?, number? Returns curr, max, the unrounded curr (smooth sources), and stacks or charges.
---@field smooth boolean? `read` rounds its current value, and gives the unrounded one third, for a bar's Smooth fill.
---@field timed boolean? Values are times in seconds (cooldowns, timed buffs, channels), which bar ticks and the radial swipe need.
---@field state "cooldown"|"active"|nil Whether running means on cooldown or active (buffs, debuffs, channels), for the Icon display's dimming and hiding; nil for values with no on/off.
---@field onOff boolean? Has no duration: only on or off, or a count (a toggled buff, an Other target debuff), so a swipe has nothing to show.
---@field hasStacks boolean? A buff that reports its stack count, for $stacks.
---@field hasAmmo boolean? Reports its ammo from `details`, for $ammo.
---@field hasTarget boolean? About the player's target: reports its details from `details`, for $target, $level, $hitChance and $weakness.
---@field details fun(): string?, integer?, integer?, string?, TextInfo? | nil Name, sprite icon, item icon, $ammo and the target's details right now, instead of the fields (see Details).
---@field textInfo TextInfo? Text details that never change, for a source without `details` (a toggled buff's compact values).
---@field category string? A category id of its type's (see DataType.categories); nil for a type without them.
---@field movedFrom string[]? Ids it used to have, so auras saved with them follow it.
---@field ability AbilityEntry? Its ability, so a greater icon swap can be picked up (ApplyGreaterIcons).
---@field keybind (fun(): string?)? For an ability, its keybind on the action bars (see Keybind).
---@field eofKeybind (fun(): string?)? For a special attack, the Essence of Finality special's keybind on the action bars.
---@field usable (fun(): boolean?)? For an ability, whether the game's action bars show it as usable now; nil when it isn't on a bar (see Usable).
---@field uses (fun(): integer)? For an ability the game names when it's used, how many times it's been used this session, going up by one each use (see Uses).
---@field isLastCountdown (fun(): boolean)? For a timed source whose countdown can be followed by another before it ends (an ability with a second charge), whether the one running is the last; nil when it always is.
---@field presses (fun(): integer)? For an ability, how many times a key it's bound to on the action bars has been pressed this session, going up with each press (see Presses).
---@field queueEffect (fun(): number?, number?)? For an ability, how the game's queue effect over its action bar slot looks now (see QueueEffect).

--- A group of a data type's sources, picked before the source.
---@class DataCategory
---@field id string Stable: sources name it.
---@field label string

---@class DataType
---@field id string
---@field label string
---@field categories DataCategory[]? Its sources' groups, in the picker's order; nil to list them all together.

---@type DataType[]
local TYPES = {
    { id = "player", label = "Player" },
    { id = "familiar", label = "Familiar" },
    { id = "target", label = "Target" },
    { id = "cooldown", label = "Ability cooldown" },
    { id = "specialAttack", label = "Special attack cooldown" },
    { id = "buff", label = "Buff" },
    { id = "debuff", label = "Debuff" },
    { id = "targetDebuff", label = "Target debuff", categories = targetDebuffSources.CATEGORIES },
    { id = "channel", label = "Channel" },
    { id = "stalledAbility", label = "Stalled ability" },
    { id = "extraAction", label = "Extra action button" },
}

dataSources.EQUIPPED_SPECIAL_ID = specialAttacks.EQUIPPED_ID

-- Data types that were renamed or split, to the one a check saved with the
-- old id moves to when it has no source picked (see CurrentType).
local RENAMED_TYPES = { resource = "player" }

---@type DataSource[] Every source, in the picker's order (see rebuildSources).
local SOURCES = {}
---@type table<string, string> Every old id to its current one: cooldowns.RENAMED_IDS plus the sources' movedFrom (a buff's duplicates, a channel's old buff id). Rebuilt with the sources.
local MOVED_IDS = {}

-- Each type's sources. All but the player's, the familiar's, the target's,
-- the target debuffs and the stalled ability are rebuilt from game config
-- as it becomes readable.
local playerList = player.Build()
local familiarList = familiar.Build()
local targetList = target.Build()
local cooldownList = {}
local specialAttackList = {}
local buffList = {}
local debuffList = {}
local targetDebuffList = targetDebuffSources.Build()
local channelList = {}
local stalledAbilityList = stalledAbilitySources.Build()
local extraActionList = {}
---@type table<string, DataSource>
local SOURCES_BY_ID = {}
-- Whether the cooldowns came from the ability catalogue rather than FALLBACK.
local usingCatalogue = false

--- Rebuilds SOURCES, the id lookup and MOVED_IDS from the lists.
local function rebuildSources()
    for index = #SOURCES, 1, -1 do
        SOURCES[index] = nil
    end

    local lists = { playerList, familiarList, targetList, cooldownList, specialAttackList, buffList, debuffList,
        targetDebuffList, channelList, stalledAbilityList, extraActionList }
    for _, list in ipairs(lists) do
        for _, source in ipairs(list) do
            SOURCES[#SOURCES + 1] = source
        end
    end

    for key in pairs(SOURCES_BY_ID) do
        SOURCES_BY_ID[key] = nil
    end

    for _, source in ipairs(SOURCES) do
        SOURCES_BY_ID[source.id] = source
    end

    MOVED_IDS = {}

    for oldID, sourceID in pairs(cooldowns.RENAMED_IDS) do
        MOVED_IDS[oldID] = sourceID
    end

    for _, source in ipairs(SOURCES) do
        for _, oldID in ipairs(source.movedFrom or {}) do
            MOVED_IDS[oldID] = source.id

            -- Auras still saved with it read the source in its place.
            if SOURCES_BY_ID[oldID] == nil then
                SOURCES_BY_ID[oldID] = source
            end
        end
    end
end

--- Builds what else comes from the ability catalogue, once the cooldowns
--- are built: the buffs (which link to their abilities' greater icons), the
--- channels and the stalled ability's names.
local function buildFromAbilities()
    buffList, debuffList = buffs.Build(cooldownList)
    channelList = channels.Build(usingCatalogue)
    stalledAbilitySources.MapAbilities(usingCatalogue)
end

-- Buffs and extra action buttons come in later: their catalogues load in
-- the background once in game (see Auras/source-sync), then RefreshBuffs
-- and RefreshExtraActions list them.
cooldownList, usingCatalogue = cooldowns.Build()
specialAttackList = specialAttacks.Build()
buildFromAbilities()
extraActionList = extraActions.Build()
rebuildSources()

--- Tries the ability catalogue again if it couldn't be read before, e.g. on
--- entering the game, rebuilding everything built from it.
---@return boolean changed Whether the sources changed, so displays showing them (names, icons) need refreshing.
function dataSources.Refresh()
    if usingCatalogue then
        return false
    end

    cooldownList, usingCatalogue = cooldowns.Build()

    if not usingCatalogue then
        return false
    end

    buildFromAbilities()
    rebuildSources()
    return true
end

--- Rebuilds the buff and debuff sources, and the special attacks found with
--- them, after the buff catalogue changed (its background scan found different
--- buffs).
function dataSources.RefreshBuffs()
    specialAttackList = specialAttacks.Build()
    buffList, debuffList = buffs.Build(cooldownList)
    rebuildSources()
end

--- Rebuilds the extra action button sources, once their catalogue has loaded.
function dataSources.RefreshExtraActions()
    extraActionList = extraActions.Build()
    rebuildSources()
end

--- The special source "Equipped weapon" stands for now: the worn weapon's,
--- otherwise, when remembering, the last one worn this session.
---@param remember boolean
---@return string? sourceID nil if there's none.
function dataSources.EquippedSpecialID(remember)
    return specialAttacks.EquippedSpecialID(remember)
end

--- Copies each source's ability icon onto it, after greater unlocks changed.
local function syncAbilityIcons()
    for _, source in ipairs(SOURCES) do
        if source.ability ~= nil then
            source.icon = source.ability.icon
        end
    end
end

--- Switches unlocked greater abilities to their greater icons (see
--- ability-catalogue).
---@return boolean changed Whether any icon changed, so displays showing them need refreshing.
---@return boolean complete false while some unlock flags haven't arrived.
function dataSources.ApplyGreaterIcons()
    if not usingCatalogue then
        return false, false
    end

    local changed, complete = abilityCatalogue.ApplyGreaterUnlocks()
    if changed then
        syncAbilityIcons()
    end

    return changed, complete
end

--- Follows a var update that may be a greater unlock flag.
---@param name string The var's name.
---@param value any
---@return boolean changed Whether any icon changed.
function dataSources.OnVarChanged(name, value)
    if not usingCatalogue or not abilityCatalogue.OnVarChanged(name, value) then
        return false
    end

    syncAbilityIcons()
    return true
end

--- Lets the next login check greater unlocks again.
function dataSources.ResetGreaterIcons()
    abilityCatalogue.Reset()
end

--- Every data type, in the picker's order.
---@return DataType[]
function dataSources.Types()
    return TYPES
end

--- A data type's categories (see DataType.categories).
---@param typeID string
---@return DataCategory[]? categories nil for a type without them, or an unknown one.
function dataSources.Categories(typeID)
    for _, dataType in ipairs(TYPES) do
        if dataType.id == typeID then
            return dataType.categories
        end
    end

    return nil
end

--- The sources of one data type, or of one of its categories, in registry order.
---@param typeID string
---@param categoryID string? nil for all of the type's categories.
---@return DataSource[]
function dataSources.ListByType(typeID, categoryID)
    local list = {}
    for _, source in ipairs(SOURCES) do
        local isInCategory = categoryID == nil or source.category == categoryID
        if source.type == typeID and isInCategory then
            list[#list + 1] = source
        end
    end

    return list
end

--- Every source.
---@return DataSource[]
function dataSources.List()
    return SOURCES
end

--- The current id for a saved source id, which may predate a rename.
---@param sourceID string
---@return string
function dataSources.CurrentID(sourceID)
    return MOVED_IDS[sourceID] or sourceID
end

--- The data type a saved check should name: its source's type, when the source
--- is known (a source can move to another type, e.g. Resource splitting into
--- Player and Target), otherwise the type it names, or what that type became.
---@param typeID string? nil for the aura's source.
---@param sourceID string?
---@return string?
function dataSources.CurrentType(typeID, sourceID)
    if typeID == nil then
        return nil
    end

    local source = sourceID ~= nil and dataSources.Get(dataSources.CurrentID(sourceID)) or nil
    if source ~= nil then
        return source.type
    end

    return RENAMED_TYPES[typeID] or typeID
end

--- A source by id (or an old id it moved from).
---@param sourceID string?
---@return DataSource? source nil if unknown.
function dataSources.Get(sourceID)
    if sourceID == nil then
        return nil
    end

    return SOURCES_BY_ID[sourceID]
end

--- The source an aura reads, for what it decides about the display (timed,
--- on/off, smooth).
---@param aura Aura
---@return DataSource? source nil if unknown.
function dataSources.ForAura(aura)
    return dataSources.Get(aura.source)
end

--- What an aura is named when it picks a source: its label, or its
--- `auraName` where the label alone is unclear (the Familiar type's
--- "Lifepoints" is "Familiar lifepoints").
---@param source DataSource
---@return string
function dataSources.AuraName(source)
    return source.auraName or source.label
end

-- Where sources' images are (see DataSource.iconImage), each with a
-- greyscale copy named with this ending.
local ICON_IMAGE_FOLDER = "DataSourceIcons"
local GREY_SUFFIX = "_grey"
---@type table<userdata, userdata> Each source image found to its grey copy.
local greyImages = {}

--- One of the sources' images, by name, noting its grey copy; nil until a
--- plugin refresh (prf) has loaded it. Looked up once found
--- (gameApi.Cached), so displays get the same image every frame and see no
--- change.
---@param name string
---@return userdata?
local function iconImage(name)
    local image = gameApi.ResourceImage(ICON_IMAGE_FOLDER, name)
    if image ~= nil then
        greyImages[image] = gameApi.ResourceImage(ICON_IMAGE_FOLDER, name .. GREY_SUFFIX)
    end

    return image
end

--- Whether a source icon (as Details gives it) is one of our images rather
--- than a game sprite id.
---@param icon any
---@return boolean
function dataSources.IsImageIcon(icon)
    return icon ~= nil and type(icon) ~= "number"
end

--- The greyscale copy of a source icon, shipped with the plugin as images can't
--- be greyed in game: resources/GreyIcons/icon_<id>.png for a sprite, the _grey
--- copy for one of the plugin's images. A new image needs a plugin refresh.
---@param icon integer|userdata? A sprite id, or an image Details gave.
---@return userdata? grey nil if it has none.
function dataSources.GreyIcon(icon)
    if icon == nil then
        return nil
    end

    if dataSources.IsImageIcon(icon) then
        return greyImages[icon]
    end

    return gameApi.ResourceImage("GreyIcons", "icon_" .. tostring(icon))
end

--- A source's name, sprite icon and item icon as they are now: the source's,
--- except "Any channel", which takes whatever is being channelled,
--- "Equipped weapon", which takes the worn weapon's special, an ability
--- with recast stages, which takes its current stage, the quiver, which
--- shows its ammo, and the "Any" extra action button, which takes the button's.
--- A source with an iconImage gives that image where a sprite id goes.
---@param sourceID string?
---@return string? name nil if the source is unknown.
---@return integer|userdata? spriteID A sprite id, or one of our images (see IsImageIcon).
---@return integer? objectID
---@return string? ammo The quiver's ammo, for $ammo; nil for every other source.
---@return TextInfo? info The target's details, for a target source's target fields, or the source's textInfo.
function dataSources.Details(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil then
        return nil
    end

    local image = source.iconImage ~= nil and gameApi.Cached(iconImage, source.iconImage) or nil
    if source.details ~= nil then
        local name, icon, object, ammo, info = source.details()

        -- Its image stands in while its details give no icon.
        if icon == nil and object == nil then
            icon = image
        end

        return name, icon, object, ammo, info
    end

    return source.name or source.label, source.icon or image, source.iconObject, nil, source.textInfo
end

--- Whether the game's action bars show a source's ability as usable now (a
--- shield it needs worn, enough adrenaline for its current cost).
---@param sourceID string
---@return boolean? usable nil for a source that isn't for an ability, or one that isn't on an action bar.
function dataSources.Usable(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.usable == nil then
        return nil
    end

    return source.usable()
end

--- How many times a source's ability has been used this session (see
--- DataSource.uses).
---@param sourceID string?
---@return integer? count nil for a source that isn't for an ability.
function dataSources.Uses(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.uses == nil then
        return nil
    end

    return source.uses()
end

--- How many times a key a source's ability is bound to has been pressed
--- this session (see DataSource.presses).
---@param sourceID string?
---@return integer? count nil for a source that isn't for an ability.
function dataSources.Presses(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.presses == nil then
        return nil
    end

    return source.presses()
end

--- How the game's queue effect over a source's ability's action bar slot
--- looks now: shown while it's queued, and fading once it fires.
---@param sourceID string?
---@return number? alpha 0 to 1; nil while it shows none, or for a source that isn't for an ability.
---@return number? rotation Its arc's, in turns (0 to 1).
function dataSources.QueueEffect(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.queueEffect == nil then
        return nil, nil
    end

    return source.queueEffect()
end

--- A source's ability's keybind: its first slot's on the action bars, the
--- main bar first, then the additional bars in order.
---@param sourceID string
---@return string? keybind nil for a source that isn't for an ability, one not on a bar, or a slot without one.
function dataSources.Keybind(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.keybind == nil then
        return nil
    end

    return source.keybind()
end

--- A special attack source's Essence of Finality keybind (see
--- DataSource.eofKeybind).
---@param sourceID string
---@return string? keybind nil for a source that isn't for a special attack, or when the slot isn't on a bar or has none.
function dataSources.EofKeybind(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil or source.eofKeybind == nil then
        return nil
    end

    return source.eofKeybind()
end

-- Text fields every source fills.
local COMMON_TEXT_FIELDS = { value = true, max = true, percent = true, name = true }
-- Text fields about the player's target, which target sources fill.
local TARGET_TEXT_FIELDS = { target = true, level = true, hitChance = true, weakness = true }

--- Whether a source fills a text field: every source has $value, $max,
--- $percent and $name; $charges is an ability's, $stacks a stacking buff's,
--- $ammo the quiver's, and the target fields a target source's (a target
--- debuff's, or the target's lifepoints).
---@param sourceID string?
---@param field TextFieldID
---@return boolean
function dataSources.FillsTextField(sourceID, field)
    if COMMON_TEXT_FIELDS[field] then
        return true
    end

    local source = dataSources.Get(sourceID)
    if source == nil then
        return false
    end

    if field == "charges" then
        return source.type == "cooldown"
    end

    if field == "stacks" then
        return source.hasStacks == true
    end

    if field == "ammo" then
        return source.hasAmmo == true
    end

    if field == "keybind" then
        return source.keybind ~= nil
    end

    if field == "eofKeybind" then
        return source.eofKeybind ~= nil
    end

    return TARGET_TEXT_FIELDS[field] == true and source.hasTarget == true
end

--- A source's values now (see DataSource.read).
---@param sourceID string?
---@return number? curr nil when the source is unknown or no player is logged in.
---@return number? max
---@return number? unroundedCurr
---@return number? stacks
function dataSources.Read(sourceID)
    if not gameApi.PlayerAvailable() then
        return nil
    end

    return dataSources.ReadAvailable(sourceID)
end

--- Read, for a caller that has already checked the player is available (the
--- aura manager checks once a frame rather than once per source).
---@param sourceID string?
---@return number? curr nil when the source is unknown.
---@return number? max
---@return number? unroundedCurr
---@return number? stacks
function dataSources.ReadAvailable(sourceID)
    local source = dataSources.Get(sourceID)
    if source == nil then
        return nil
    end

    return source.read()
end

return dataSources
