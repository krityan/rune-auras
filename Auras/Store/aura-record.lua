-- The Aura record: its fields and defaults, what a group is, and the
-- conversion between an aura and its saved form (Load, Save and sharing all
-- go through FromSaved and ToSaved). Holds no auras itself.

--- An aura or group, as the plugin holds it (colours as numbers). Display
--- types add their options through their `defaults`.
---
--- A group (display "group") has no size: its anchor and x/y place a point
--- that its contents are placed from, so it moves as one. Groups nest; a
--- nested group has only an offset from its parent's point. A dynamic group
--- (display "dynamicGroup") lays out its auras from its point, so their
--- anchor and x/y are unused while in it, and it holds no groups.
---@class Aura
---@field id integer Unique, never reused.
---@field name string Shown in the aura list.
---@field display DisplayID
---@field source string? Data source id; nil until chosen.
---@field sourceOptions SourceOptions? Options for its source; nil when none are set.
---@field enabled boolean Whether it's drawn.
---@field colour integer Fill, 0xRRGGBBAA.
---@field showText boolean
---@field unlocked boolean Whether it can be dragged on screen.
---@field anchor AnchorID At the top level, the screen point x/y measure from; in a group, the point of the aura that attaches to the group's point.
---@field x number Offset from the anchor, inwards from the screen's edges; in a group, right and down from its point. Kept to a tenth (see anchors.RoundOffset).
---@field y number
---@field textColour integer 0xRRGGBBAA.
---@field textFont string Font family (see GameData/Catalogues/font-catalogue).
---@field textSize integer
---@field textTemplate string Its text: one or two fields with a separator (see Auras/Helpers/text-template).
---@field timeFormat TimeFormatID How $value and $max are written when they're times (see Auras/Helpers/text-template).
---@field decimalsBelow number Seconds; with a format that has decimals, values at or above it show whole.
---@field bareSeconds boolean With hh:mm:ss, seconds alone under a minute ("59", not "0:59").
---@field fullTicks boolean With ticks, only whole ticks, rounded down; off counts the tick under way too.
---@field percentDecimals integer Decimals $percent shows.
---@field texts TextNode[]? A Bar's or Icon's value texts; the Text display uses the aura's text fields.
---@field conditions Condition[]? Display changes made while checks pass.
---@field load AuraLoad? What decides whether it loads at all; nil: always.
---@field animations table<AuraEventID, AnimationSetting>? What it plays when each event happens; nil when it plays none. Groups have none.
---@field sounds table<AuraEventID, SoundSetting>? The game sound it plays when each event happens; nil when it plays none. Groups have none.
---@field group integer? Parent group's id; nil at the top level.
---@field width number? From the display type's defaults; groups have none.
---@field height number?

--- Options only some sources have, set in the Trigger tab and dropped when
--- the aura's source changes. Each is saved only while ticked or set.
---@class SourceOptions
---@field hideWithoutSpecial boolean? "Equipped weapon": not loaded while it stands for no special (see dataSources.EquippedSpecialID).
---@field rememberSpecial boolean? "Equipped weapon": keeps showing the last special worn after switching to a weapon without one.

local anchors = require("Auras/Helpers/anchors")
local animations = require("Auras/Registries/animations")
local sounds = require("Auras/Registries/sounds")
local conditions = require("Auras/Registries/conditions")
local dataSources = require("Auras/Registries/data-sources")
local displayTypes = require("Auras/Registries/display-types")
local groupOptions = require("Auras/Displays/Options/group")
local loadOptions = require("Auras/Registries/load-options")
local fontCatalogue = require("GameData/Catalogues/font-catalogue")
local textTemplate = require("Auras/Helpers/text-template")
local auraTexts = require("Auras/Store/aura-texts")
local savedValues = require("Auras/Store/saved-values")

local auraRecord = {}

local DECODE, ENCODE = savedValues.DECODE, savedValues.ENCODE
local isColourKey = savedValues.IsColourKey
local toInteger = savedValues.ToInteger
local encodeColour, decodeColour = savedValues.EncodeColour, savedValues.DecodeColour

auraRecord.DEFAULT_COLOUR = 0xFFFFFFFF
local DEFAULT_COLOUR = auraRecord.DEFAULT_COLOUR
local DEFAULT_DISPLAY = "bar"
-- A new aura's name, which the Trigger tab replaces with its source's name until
-- the player names it (see HasDefaultName).
local DEFAULT_NAME = "New aura"
-- What a copy's name has after the original's (see CopyName).
local COPY_SUFFIX = " copy"
local GROUP_DISPLAY = "group"
local DYNAMIC_GROUP_DISPLAY = "dynamicGroup"
local BAR_DISPLAY = "bar"
local ICON_DISPLAY = "icon"
local ORB_DISPLAY = "orb"
-- New auras sit just below the middle of the screen.
local NEW_AURA_ANCHOR = "centre"
local NEW_AURA_X, NEW_AURA_Y = 0, -150
-- New groups' points start in the middle of the screen.
local NEW_GROUP_ANCHOR = "centre"
-- Options that no longer exist, dropped on load so they stop being saved:
-- showInitialTick went with reading buffs off the buff bar.
local RETIRED_FIELDS = { showInitialTick = true }
-- Every on/off SourceOptions field.
local SOURCE_OPTION_FLAGS = { "hideWithoutSpecial", "rememberSpecial" }

--- Whether an aura is a group or a dynamic group.
---@param aura Aura?
---@return boolean
function auraRecord.IsGroup(aura)
    return aura ~= nil and (aura.display == GROUP_DISPLAY or aura.display == DYNAMIC_GROUP_DISPLAY)
end

--- Whether an aura is a dynamic group.
---@param aura Aura?
---@return boolean
function auraRecord.IsDynamicGroup(aura)
    return aura ~= nil and aura.display == DYNAMIC_GROUP_DISPLAY
end

--- Whether an aura can go in a group: a group holds anything, a dynamic
--- group only auras.
---@param group Aura? Anything but a group gives false.
---@param aura Aura
---@return boolean
function auraRecord.CanHold(group, aura)
    if not auraRecord.IsGroup(group) then
        return false
    end

    return not (auraRecord.IsDynamicGroup(group) and auraRecord.IsGroup(aura))
end

--- Whether an aura still has the name it was made with (or a copy of
--- one that did), rather than one the player gave it.
---@param aura Aura
---@return boolean
function auraRecord.HasDefaultName(aura)
    return auraRecord.NameBeforeCopies(aura.name) == DEFAULT_NAME
end

--- The name a copy of an aura gets: "Barricade" gives "Barricade copy".
---@param name string The original's name.
---@return string
function auraRecord.CopyName(name)
    return name .. COPY_SUFFIX
end

--- A name without the suffixes copying added, however many times it was
--- copied: "Barricade copy copy" gives "Barricade". So a copy whose original
--- was named after its source still counts as named after it.
---@param name string
---@return string
function auraRecord.NameBeforeCopies(name)
    while #name > #COPY_SUFFIX and name:sub(-#COPY_SUFFIX) == COPY_SUFFIX do
        name = name:sub(1, -#COPY_SUFFIX - 1)
    end

    return name
end

--- Fills in the display type's option defaults the aura lacks.
---@param aura Aura Changed in place.
local function applyDisplayDefaults(aura)
    local displayType = displayTypes.Get(aura.display)
    if displayType == nil then
        return
    end

    for key, value in pairs(displayType.options.defaults or {}) do
        if aura[key] == nil then
            aura[key] = value
        end
    end
end

--- Gives an Icon made from a Bar the Icon's default background: switching type
--- kept the Bar's (a 70% black), which Icons ignored until they had a
--- background colour.
---@param aura Aura Changed in place, before applyDisplayDefaults.
local function dropBarBackground(aura)
    if aura.display ~= ICON_DISPLAY then
        return
    end

    local barType = displayTypes.Get(BAR_DISPLAY)
    local barBackground = barType and barType.options.defaults.backgroundColour
    if aura.backgroundColour == barBackground then
        aura.backgroundColour = nil
    end
end

-- The linear wipe's old id, from when it only wiped up from the bottom edge.
local OLD_LINEAR_SWIPE = "vertical"
local LINEAR_SWIPE = "linear"

--- Gives an icon saved with the old vertical wipe the linear wipe, and an
--- orb saved with the old vertical fill the linear fill, whose default
--- directions (up from the bottom edge) look the same.
---@param aura Aura Changed in place.
local function renameVerticalWipe(aura)
    if aura.display == ICON_DISPLAY and aura.swipeStyle == OLD_LINEAR_SWIPE then
        aura.swipeStyle = LINEAR_SWIPE
    end

    if aura.display == ORB_DISPLAY and aura.fillStyle == OLD_LINEAR_SWIPE then
        aura.fillStyle = LINEAR_SWIPE
    end
end

--- Gives each of an aura's checks the data type its source is in now (see
--- dataSources.CurrentType): types can be renamed or split, as Resource
--- became Player and Target.
---@param aura Aura Changed in place.
local function updateCheckTypes(aura)
    for _, condition in ipairs(aura.conditions or {}) do
        for _, check in ipairs(condition.checks) do
            check.sourceType = dataSources.CurrentType(check.sourceType, check.source)
        end
    end
end

--- Drops an aura's empty condition list, animations, sounds and load tables, so an
--- aura with none saves and exports no empty tables. Unticked load options
--- keep their value (ticking one again brings back what was picked), so
--- they stay.
---@param aura Aura Changed in place.
function auraRecord.Tidy(aura)
    if aura.conditions ~= nil and #aura.conditions == 0 then
        aura.conditions = nil
    end

    if aura.animations ~= nil and next(aura.animations) == nil then
        aura.animations = nil
    end

    if aura.sounds ~= nil and next(aura.sounds) == nil then
        aura.sounds = nil
    end

    if aura.sourceOptions ~= nil and next(aura.sourceOptions) == nil then
        aura.sourceOptions = nil
    end

    local load = aura.load
    if load == nil then
        return
    end

    if load.options ~= nil and next(load.options) == nil then
        load.options = nil
    end

    if load.options == nil then
        aura.load = nil
    end
end

--- A new aura with default options, not yet in the list. Below the middle
--- of the screen at the top level, on the group's point in one.
---@param auraID integer
---@param groupID integer? Group to put it in (not checked); nil for the top level.
---@return Aura
function auraRecord.NewAura(auraID, groupID)
    local aura = {
        id = auraID,
        name = DEFAULT_NAME,
        display = DEFAULT_DISPLAY,
        source = nil,
        enabled = true,
        colour = DEFAULT_COLOUR,
        showText = true,
        unlocked = false,
        anchor = NEW_AURA_ANCHOR,
        x = NEW_AURA_X,
        y = NEW_AURA_Y,
        textColour = auraTexts.DEFAULT_COLOUR,
        textFont = fontCatalogue.DEFAULT_FONT,
        textSize = fontCatalogue.DEFAULT_SIZE,
        timeFormat = textTemplate.DEFAULT_TIME_FORMAT,
        decimalsBelow = auraTexts.DEFAULT_DECIMALS_BELOW,
        bareSeconds = false,
        fullTicks = true,
        percentDecimals = auraTexts.DEFAULT_PERCENT_DECIMALS,
        group = groupID,
    }

    -- The usual spot below the middle of the screen can be outside a group.
    if groupID ~= nil then
        aura.x, aura.y = 0, 0
    end

    applyDisplayDefaults(aura)
    aura.textTemplate = aura.textTemplate or textTemplate.DEFAULT
    auraTexts.Ensure(aura)
    return aura
end

--- A new, empty group of either kind, not yet in the list. Its point
--- starts at the middle of the screen, or on its parent's point.
---@param groupID integer
---@param parentID integer? Parent group (not checked); nil for the top level.
---@param display DisplayID GROUP_DISPLAY or DYNAMIC_GROUP_DISPLAY.
---@param name string
---@return Aura group
local function newGroupOf(groupID, parentID, display, name)
    local group = {
        id = groupID,
        name = name,
        display = display,
        enabled = true,
        unlocked = false,
        anchor = NEW_GROUP_ANCHOR,
        x = 0,
        y = 0,
        group = parentID,
    }
    applyDisplayDefaults(group)
    return group
end

--- A new, empty group, not yet in the list (see newGroupOf).
---@param groupID integer
---@param parentID integer? Parent group (not checked); nil for the top level.
---@return Aura group
function auraRecord.NewGroup(groupID, parentID)
    return newGroupOf(groupID, parentID, GROUP_DISPLAY, "New group")
end

--- A new, empty dynamic group, not yet in the list (see newGroupOf). Its
--- parent must not be a dynamic group, which holds auras only.
---@param groupID integer
---@param parentID integer? Parent group (not checked); nil for the top level.
---@return Aura group
function auraRecord.NewDynamicGroup(groupID, parentID)
    return newGroupOf(groupID, parentID, DYNAMIC_GROUP_DISPLAY, "New dynamic group")
end

--- Prepares an aura for a new display type, before `display` is set:
--- resets its options to the new type's defaults and carries its text
--- styling across.
---@param aura Aura Still of its old type. Changed in place.
---@param newDisplay DisplayID
local function prepareDisplayChange(aura, newDisplay)
    -- A colour still at the old type's default (a segmented bar's green)
    -- wasn't picked, so it goes back to the store's default rather than
    -- following the aura into a type without one.
    local oldType = displayTypes.Get(aura.display)
    local oldDefaults = oldType and oldType.options.defaults or {}
    if oldDefaults.colour ~= nil and aura.colour == oldDefaults.colour then
        aura.colour = DEFAULT_COLOUR
    end

    -- Options mean different things per display type (a bar is wide, an
    -- icon square with a thinner border), so take all of the new type's
    -- defaults rather than keeping the old type's values.
    local newType = displayTypes.Get(newDisplay)
    for option, default in pairs(newType and newType.options.defaults or {}) do
        aura[option] = default
    end

    local leavingTextNodes = auraTexts.TypeUsesNodes(aura.display) and not auraTexts.TypeUsesNodes(newDisplay)
    if leavingTextNodes then
        auraTexts.CopyFirstToAura(aura)
    end
end

--- Sets one of an aura's fields. Changing `display` resets the options to
--- the new type's defaults and carries text styling across, so the aura
--- looks the same.
---@param aura Aura Changed in place.
---@param key string An Aura field, or a display type option.
---@param value any
function auraRecord.SetField(aura, key, value)
    local changesDisplay = key == "display" and value ~= aura.display
    if changesDisplay then
        prepareDisplayChange(aura, value)
    end

    aura[key] = value

    if key == "display" then
        applyDisplayDefaults(aura)
        auraTexts.Ensure(aura)
    end
end

--- A list if `value` is a table, otherwise an empty one, for looping over
--- fields of saves that may be damaged.
---@param value any
---@return table
local function listOrEmpty(value)
    return type(value) == "table" and value or {}
end

--- Copies a condition's checks, dropping malformed ones. Checks used to be
--- joined one by one with AND/OR (`join`), which is dropped.
---@param savedChecks any
---@return table[] checks
---@return boolean joinedByOr Whether any old check was joined with OR.
local function copyChecks(savedChecks)
    local checks, joinedByOr = {}, false
    for _, savedCheck in ipairs(listOrEmpty(savedChecks)) do
        if type(savedCheck) == "table" then
            local check = conditions.Copy(savedCheck)
            if check.join == "or" then
                joinedByOr = true
            end

            check.join = nil
            checks[#checks + 1] = check
        end
    end

    return checks, joinedByOr
end

--- Converts one condition change. A colour that doesn't decode is dropped
--- with its change: encoding it back would error on load.
---@param change any
---@param direction boolean DECODE or ENCODE.
---@return table? change nil if it's malformed or names no known property.
local function convertChange(change, direction)
    if type(change) ~= "table" then
        return nil
    end

    -- Conditions briefly offered "Dim while active"; it became Desaturate,
    -- which is what it was used for.
    if change.property == "dimWhileActive" then
        change = { property = "desaturate", value = change.value }
    end

    local property = conditions.Property(change.property)
    if property == nil then
        return nil
    end

    local value = change.value
    if property.kind == "colour" then
        if direction == DECODE then
            value = decodeColour(value)

            if value == nil then
                return nil
            end
        elseif value ~= nil then
            value = encodeColour(value)
        end
    end

    -- `text` names the text node a change is for.
    return { property = change.property, value = value, text = tonumber(change.text) }
end

--- Copies a conditions list between its saved form (colours as hex) and
--- the one the plugin uses. Decoding drops anything malformed and upgrades
--- older saves; every condition gets a key.
---@param list any
---@param direction boolean DECODE (saved to plugin form) or ENCODE.
---@return Condition[]? conditions nil if there are none.
local function convertConditions(list, direction)
    if type(list) ~= "table" then
        return nil
    end

    local converted = {}
    for _, condition in ipairs(list) do
        if type(condition) == "table" then
            local checks, joinedByOr = copyChecks(condition.checks)
            local match = condition.match == "any" and "any" or "all"

            -- An old condition with an OR is closest to "any".
            if condition.match == nil and joinedByOr then
                match = "any"
            end

            local changes = {}
            for _, change in ipairs(listOrEmpty(condition.changes)) do
                changes[#changes + 1] = convertChange(change, direction)
            end

            converted[#converted + 1] = {
                match = match,
                key = tonumber(condition.key),
                checks = checks,
                changes = changes,
            }
        end
    end

    -- Conditions saved before keys existed get one (see conditions.NextKey).
    for _, condition in ipairs(converted) do
        if condition.key == nil then
            condition.key = conditions.NextKey(converted)
        end
    end

    return #converted > 0 and converted or nil
end

--- Copies source options, keeping only the known ones that are ticked.
---@param saved any
---@return SourceOptions? options nil if none are ticked.
function auraRecord.CopySourceOptions(saved)
    if type(saved) ~= "table" then
        return nil
    end

    local options = {}
    for _, key in ipairs(SOURCE_OPTION_FLAGS) do
        if saved[key] == true then
            options[key] = true
        end
    end

    if next(options) == nil then
        return nil
    end

    return options
end

--- Converts an aura's animations between the saved form and the one the
--- plugin holds, checking them (see animations.Clean): a Flash colour is a
--- hex string when saved, as a number that big loses its alpha byte.
---@param value any
---@param direction string DECODE (saved to held) or ENCODE (held to saved).
---@return table<AuraEventID, AnimationSetting>? settings nil if there are none.
local function convertAnimations(value, direction)
    if type(value) ~= "table" then
        return nil
    end

    if direction == ENCODE then
        local settings = animations.Clean(value)
        for _, setting in pairs(settings or {}) do
            if setting.colour ~= nil then
                setting.colour = encodeColour(setting.colour)
            end
        end

        return settings
    end

    local decoded = {}
    for eventID, setting in pairs(value) do
        if type(setting) == "table" then
            local copy = conditions.Copy(setting)
            copy.colour = decodeColour(setting.colour)
            decoded[eventID] = copy
        end
    end

    return animations.Clean(decoded)
end

--- Checks a saved (or exported) aura's animations, keeping them in the
--- saved form.
---@param saved any
---@return table? animations nil if there are none.
function auraRecord.CopySavedAnimations(saved)
    return convertAnimations(convertAnimations(saved, DECODE), ENCODE)
end

--- A saved field's value as the plugin holds it.
---@param key string
---@param value any
---@return any
local function loadField(key, value)
    if key == "conditions" then
        return convertConditions(value, DECODE)
    end

    if key == "texts" then
        return auraTexts.Convert(value, DECODE)
    end

    -- Load options are plain values (no colours), so a copy is all they need.
    if key == "load" then
        return type(value) == "table" and conditions.Copy(value) or nil
    end

    if key == "sourceOptions" then
        return auraRecord.CopySourceOptions(value)
    end

    if key == "animations" then
        return convertAnimations(value, DECODE)
    end

    -- Sound settings are small numbers and plain strings: checked, but not converted.
    if key == "sounds" then
        return sounds.Clean(value)
    end

    if isColourKey(key) then
        return decodeColour(value)
    end

    -- A group's scale and an offset keep a decimal (see groupOptions.Scale
    -- and anchors.RoundOffset).
    if key == "scale" then
        return groupOptions.Scale(value)
    end

    local isOffset = key == "x" or key == "y"
    if isOffset and type(value) == "number" then
        return anchors.RoundOffset(value)
    end

    -- Every other numeric aura field (id, position, sizes) is an integer.
    if type(value) == "number" then
        return toInteger(value)
    end

    return value
end

--- Turns a saved record (or an imported one) into an Aura: decodes
--- colours, rounds numbers, upgrades old fields, fills in every default and
--- drops empty tables.
---@param saved any
---@return Aura? aura nil if it isn't a record with an id.
function auraRecord.FromSaved(saved)
    if type(saved) ~= "table" or toInteger(saved.id) == nil then
        return nil
    end

    local aura = {}
    for key, value in pairs(saved) do
        if not RETIRED_FIELDS[key] then
            aura[key] = loadField(key, value)
        end
    end

    aura.name = tostring(saved.name or "Aura")
    aura.display = displayTypes.Get(saved.display) ~= nil and saved.display or DEFAULT_DISPLAY
    aura.enabled = saved.enabled ~= false

    -- Source ids can be renamed (e.g. cooldowns now follow their var name).
    if aura.source ~= nil then
        aura.source = dataSources.CurrentID(aura.source)
    end

    -- Older saves and exports can hold Hide changes and custom load
    -- checks, which nothing applies.
    conditions.DropRetiredChanges(aura.conditions)
    loadOptions.DropRetired(aura.load)
    updateCheckTypes(aura)
    loadOptions.Upgrade(aura.load)
    aura.colour = aura.colour or DEFAULT_COLOUR
    aura.showText = saved.showText ~= false
    aura.unlocked = saved.unlocked == true
    -- Auras saved before anchors existed were positioned from the top left.
    aura.anchor = aura.anchor or anchors.DEFAULT
    aura.x = aura.x or 0
    aura.y = aura.y or 0
    aura.textColour = aura.textColour or auraTexts.DEFAULT_COLOUR
    aura.textFont = aura.textFont or fontCatalogue.DEFAULT_FONT
    aura.textSize = aura.textSize or fontCatalogue.DEFAULT_SIZE
    auraTexts.MigrateLimitDecimals(aura)
    aura.decimalsBelow = aura.decimalsBelow or auraTexts.DEFAULT_DECIMALS_BELOW
    aura.bareSeconds = saved.bareSeconds == true
    aura.fullTicks = saved.fullTicks ~= false
    aura.percentDecimals = aura.percentDecimals or auraTexts.DEFAULT_PERCENT_DECIMALS
    dropBarBackground(aura)
    renameVerticalWipe(aura)
    applyDisplayDefaults(aura)
    aura.textTemplate = aura.textTemplate or textTemplate.DEFAULT
    auraTexts.Ensure(aura)
    auraTexts.Fill(aura)
    auraTexts.MoveHideWhenReady(aura)
    auraRecord.Tidy(aura)
    return aura
end

--- An aura's saved form, as Save writes and export shares it: colours as
--- hex, nested lists copied.
---@param aura Aura
---@return table record
function auraRecord.ToSaved(aura)
    local copy = {}
    for key, value in pairs(aura) do
        if key == "conditions" then
            copy[key] = convertConditions(value, ENCODE)
        elseif key == "texts" then
            copy[key] = auraTexts.Convert(value, ENCODE)
        elseif key == "load" then
            copy[key] = conditions.Copy(value)
        elseif key == "sourceOptions" then
            copy[key] = auraRecord.CopySourceOptions(value)
        elseif key == "animations" then
            copy[key] = convertAnimations(value, ENCODE)
        elseif key == "sounds" then
            copy[key] = sounds.Clean(value)
        else
            copy[key] = isColourKey(key) and encodeColour(value) or value
        end
    end

    return copy
end

return auraRecord
