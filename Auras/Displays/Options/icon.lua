-- An Icon aura's options: defaults, limits, choices and the swipe styles that
-- suit a source. Kept apart from the drawing code (Auras/Displays/icon) so
-- reading them doesn't load it.

--- An icon aura's options.
---@class IconOptions: Aura
---@field swipeStyle "radial"|"linear"|"none"
---@field swipeColour integer
---@field iconColour integer Multiplied into the icon (white leaves it as it is), e.g. blue while there's not enough adrenaline, through a condition.
---@field backgroundColour integer Behind the icon: shows through its transparent parts (an item's edges).
---@field borderColour integer Drawn inside the icon's square; the icon is inset by its thickness.
---@field borderThickness integer
---@field invertSwipe boolean Cover what's done instead of what's left, so the swipe grows.
---@field swipeAnticlockwise boolean The radial's edge turns anticlockwise rather than clockwise.
---@field wipeDirection "right"|"left"|"down"|"up" The way the linear wipe grows: right from the left edge, left from the right, down from the top, up from the bottom.
---@field dimWhileActive boolean Grey the icon while the value is above 0 (a buff: while inactive).
---@field hideWhileInactive boolean Hide a buff's icon while it's inactive.
---@field hideWhileActive boolean Hide a buff's icon while it's active, e.g. to only show a missing buff.
---@field showActiveBelow number With hideWhileActive, show again once the time left drops to this many seconds (0: stays hidden).
---@field showQueued boolean For an ability, show the action bar's queue effect over the icon while it's queued.
---@field desaturate boolean? Set only by a condition: greyed whatever the value.
---@field iconSprite integer A sprite shown in place of the source's icon (one the icon catalogue offers); SOURCE_ICON for none.
---@field iconItem integer An item whose icon is shown in place of the source's icon; SOURCE_ICON for none. Wins over iconSprite.

---@class IconDisplayOptions: DisplayOptions
local iconOptions = {}

-- Its value texts are text nodes (see auraTexts.Ensure in Auras/Store/aura-texts).
iconOptions.usesTextNodes = true

-- iconSprite's and iconItem's value while the source's icon shows.
iconOptions.SOURCE_ICON = -1

iconOptions.defaults = {
    -- Kept equal; the editor offers a single size (see UI/Editor/Types/icon).
    width = 48,
    height = 48,
    swipeStyle = "radial",
    swipeColour = 0x000000B4,
    iconColour = 0xFFFFFFFF,
    backgroundColour = 0x000000FF,
    borderColour = 0x000000FF,
    borderThickness = 1,
    invertSwipe = false,
    swipeAnticlockwise = false,
    wipeDirection = "up",
    dimWhileActive = true,
    hideWhileInactive = false,
    hideWhileActive = false,
    showActiveBelow = 0,
    showQueued = false,
    iconSprite = iconOptions.SOURCE_ICON,
    iconItem = iconOptions.SOURCE_ICON,
}

iconOptions.limits = { minSize = 16, maxSize = 256, maxBorder = 10 }

-- The linear wipe's directions, named after the way it grows, as grow
-- directions are ("right": from the left edge). A Bar's and an Orb's linear
-- fill offer the same.
iconOptions.WIPE_DIRECTIONS = {
    { id = "right", label = "Left to right" },
    { id = "left", label = "Right to left" },
    { id = "down", label = "Top to bottom" },
    { id = "up", label = "Bottom to top" },
}

-- WIPE_DIRECTIONS' ids, to check a saved one.
local WIPE_DIRECTION_IDS = {}
for _, direction in ipairs(iconOptions.WIPE_DIRECTIONS) do
    WIPE_DIRECTION_IDS[direction.id] = true
end

--- A linear wipe or fill direction: the one given if it's known, otherwise the
--- fallback.
---@param direction any
---@param fallback string A WIPE_DIRECTIONS id.
---@return string
function iconOptions.WipeDirection(direction, fallback)
    if WIPE_DIRECTION_IDS[direction] then
        return direction
    end

    return fallback
end

iconOptions.SWIPE_STYLES = {
    { id = "radial", label = "Radial" },
    { id = "linear", label = "Linear wipe" },
    { id = "none", label = "None" },
}

--- The icon chosen in place of the source's icon, if any: an item, otherwise a sprite.
---@param aura IconOptions
---@return integer? spriteID
---@return integer? itemID nil, with spriteID nil too, for the source's icon.
function iconOptions.ChosenIcon(aura)
    local itemID, spriteID = math.tointeger(aura.iconItem), math.tointeger(aura.iconSprite)
    if itemID ~= nil and itemID >= 0 then
        return nil, itemID
    end

    if spriteID ~= nil and spriteID >= 0 then
        return spriteID, nil
    end

    return nil, nil
end

--- Whether a swipe style can be drawn for a source. The radial times itself
--- for a timer and is drawn by hand for any other value (stacks,
--- resources). An on/off source has no amount for either to show.
---@param style string A SWIPE_STYLES id.
---@param source DataSource?
---@return boolean
local function swipeFits(style, source)
    if style == "none" then
        return true
    end

    return source == nil or not source.onOff
end

--- The swipe styles a source can be drawn with, for the editor.
---@param source DataSource?
---@return { id: string, label: string }[]
function iconOptions.SwipeStylesFor(source)
    local styles = {}
    for _, style in ipairs(iconOptions.SWIPE_STYLES) do
        if swipeFits(style.id, source) then
            styles[#styles + 1] = style
        end
    end

    return styles
end

--- The swipe style drawn: the aura's, or the first after it that fits the
--- source (radial falls back to the linear wipe, then none).
---@param style string? The aura's swipeStyle.
---@param source DataSource?
---@return string
function iconOptions.DrawnSwipe(style, source)
    style = style or iconOptions.defaults.swipeStyle
    local reached = false
    for _, candidate in ipairs(iconOptions.SWIPE_STYLES) do
        reached = reached or candidate.id == style

        if reached and swipeFits(candidate.id, source) then
            return candidate.id
        end
    end

    return "none"
end

return iconOptions
