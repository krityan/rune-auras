-- Animations: what an aura's display can do when an event happens (see
-- aura-events), the AnimationSetting record, and how each looks as it plays.

local animations = {}

---@alias AnimationKind
---| "flash"  # a bright overlay blinks over it
---| "pulse"  # fades down and back up
---| "shake"  # shakes side to side, settling
---| "fade"   # fades in, or out
---| "slide"  # slides in from a side while fading in, or out to one

---@alias SlideSide "left"|"right"|"top"|"bottom"

---@alias EndTiming
---| "withTimer"   # starts early, so it finishes as the timer runs out
---| "afterTimer"  # plays once the timer has run out

--- The animation an aura plays for one event.
---@class AnimationSetting
---@field kind AnimationKind
---@field durationMs integer How long it plays, MIN_MS to MAX_MS.
---@field side SlideSide? For Slide: the side it comes in from, or goes out to; nil for DEFAULT_SIDE.
---@field colour integer? For Flash: the overlay's colour, 0xRRGGBBAA, its alpha how bright each blink starts; nil for DEFAULT_FLASH_COLOUR.
---@field count integer? For Flash and Pulse: how many times it blinks or pulses, MIN_COUNT to MAX_COUNT; nil for DEFAULT_COUNT.
---@field endTiming EndTiming? For End on a timed source: when it plays against the timer; nil for DEFAULT_END_TIMING.

---@class AnimationKindInfo
---@field id AnimationKind
---@field label string
---@field events table<AuraEventID, boolean> The events it can play for.
---@field defaultMs integer Its duration until one is picked.
---@field hasSide boolean? It slides, so it has a side.
---@field hasColour boolean? It draws an overlay, so it has a colour.
---@field countLabel string? It repeats, so it has a count, which the editor labels this.

local ON_DATA = { start = true, finish = true, used = true, pressed = true }
local ON_VISIBILITY = { show = true, hide = true }

---@type AnimationKindInfo[]
animations.KINDS = {
    { id = "flash", label = "Flash", events = ON_DATA, defaultMs = 600, hasColour = true, countLabel = "Flashes" },
    { id = "pulse", label = "Pulse", events = ON_DATA, defaultMs = 1200, countLabel = "Pulses" },
    { id = "shake", label = "Shake", events = ON_DATA, defaultMs = 500 },
    { id = "fade", label = "Fade", events = ON_VISIBILITY, defaultMs = 300 },
    { id = "slide", label = "Slide", events = ON_VISIBILITY, defaultMs = 300, hasSide = true },
}

---@type { id: SlideSide, label: string }[]
animations.SIDES = {
    { id = "left", label = "Left" },
    { id = "right", label = "Right" },
    { id = "top", label = "Top" },
    { id = "bottom", label = "Bottom" },
}
animations.DEFAULT_SIDE = "left"

---@type { id: EndTiming, label: string }[]
animations.END_TIMINGS = {
    { id = "withTimer", label = "Before" },
    { id = "afterTimer", label = "After" },
}
animations.DEFAULT_END_TIMING = "withTimer"
-- The event an end timing is for.
animations.END_EVENT = "finish"

-- White at 70% opacity.
animations.DEFAULT_FLASH_COLOUR = 0xFFFFFFB3
local COLOUR_BITS = 0xFFFFFFFF

animations.MIN_MS, animations.MAX_MS = 100, 3000
animations.MIN_COUNT, animations.MAX_COUNT, animations.DEFAULT_COUNT = 1, 10, 2

---@type table<AnimationKind, AnimationKindInfo>
local KINDS_BY_ID = {}
for _, kind in ipairs(animations.KINDS) do
    KINDS_BY_ID[kind.id] = kind
end

-- Each side as the direction it lies in, in interface units (y counts down).
local SIDE_VECTORS = {
    left = { x = -1, y = 0 },
    right = { x = 1, y = 0 },
    top = { x = 0, y = -1 },
    bottom = { x = 0, y = 1 },
}

-- Pulse: its opacity at the lowest.
local PULSE_DIM_ALPHA = 0.25
-- Shake: how many times it swings each way, and how far at first (interface units).
local SHAKES, SHAKE_DISTANCE = 4, 6
-- Slide: how far from its place it starts or ends (interface units), and
-- the power its easing curves (see easeIn) are raised to.
local SLIDE_DISTANCE, EASE_POWER = 30, 3

--- Whether an event's animations take the display in or out (Appear,
--- Disappear), rather than playing on it as it is.
---@param eventID AuraEventID
---@return boolean
function animations.TakesInOrOut(eventID)
    return ON_VISIBILITY[eventID] == true
end

--- A kind by id.
---@param kindID any
---@return AnimationKindInfo? kind nil if unknown.
function animations.Kind(kindID)
    return KINDS_BY_ID[kindID]
end

--- The kinds that can play for an event, in list order.
---@param eventID AuraEventID
---@return AnimationKindInfo[]
function animations.KindsFor(eventID)
    local list = {}
    for _, kind in ipairs(animations.KINDS) do
        if kind.events[eventID] then
            list[#list + 1] = kind
        end
    end

    return list
end

--- The colour a setting's flash overlay is drawn in.
---@param setting AnimationSetting
---@return integer colour 0xRRGGBBAA.
function animations.FlashColour(setting)
    return setting.colour or animations.DEFAULT_FLASH_COLOUR
end

--- A new setting for a kind, at its default duration.
---@param kind AnimationKindInfo
---@return AnimationSetting
function animations.NewSetting(kind)
    return { kind = kind.id, durationMs = kind.defaultMs }
end

--- A setting as the plugin holds it: a known kind that can play for the
--- event, its duration and count whole numbers in range, and only the
--- side, colour and count its kind has, the side a known one. An end
--- timing is kept only for End, and only when it isn't the default.
---@param value any A saved or imported setting.
---@param eventID any
---@return AnimationSetting? setting nil if it can't be one.
local function cleanSetting(value, eventID)
    if type(value) ~= "table" then
        return nil
    end

    local kind = KINDS_BY_ID[value.kind]
    if kind == nil or not kind.events[eventID] then
        return nil
    end

    local durationMs = math.tointeger(value.durationMs) or kind.defaultMs
    durationMs = math.max(animations.MIN_MS, math.min(animations.MAX_MS, durationMs))
    local side = nil
    if kind.hasSide and SIDE_VECTORS[value.side] ~= nil then
        side = value.side
    end

    local colour = math.tointeger(value.colour)
    if not kind.hasColour or colour == nil then
        colour = nil
    else
        colour = colour & COLOUR_BITS
    end

    local count = math.tointeger(value.count)
    if kind.countLabel == nil or count == nil then
        count = nil
    else
        count = math.max(animations.MIN_COUNT, math.min(animations.MAX_COUNT, count))
    end

    local endTiming = nil
    if eventID == animations.END_EVENT and value.endTiming == "afterTimer" then
        endTiming = value.endTiming
    end

    return { kind = kind.id, durationMs = durationMs, side = side, colour = colour, count = count, endTiming = endTiming }
end

--- Whether an End animation plays once the timer has run out, rather
--- than starting early to finish with it.
---@param setting AnimationSetting
---@return boolean
function animations.PlaysAfterTimer(setting)
    return setting.endTiming == "afterTimer"
end

--- An aura's animations as the plugin holds them, from a save or an import
--- (which may be damaged or hand-edited): only events with a setting that
--- can play for them. Colours must already be numbers (the store turns
--- saved hex into numbers first).
---@param value any
---@return table<AuraEventID, AnimationSetting>? settings nil if there are none.
function animations.Clean(value)
    if type(value) ~= "table" then
        return nil
    end

    local settings = {}
    for eventID, setting in pairs(value) do
        settings[eventID] = cleanSetting(setting, eventID)
    end

    if next(settings) == nil then
        return nil
    end

    return settings
end

--- Rounds to the nearest whole interface unit, as positions are whole.
---@param value number
---@return integer
local function round(value)
    return math.floor(value + 0.5)
end

--- Progress that starts slow and speeds up, for a slide out.
---@param progress number 0 to 1.
---@return number
local function easeIn(progress)
    return progress ^ EASE_POWER
end

--- Progress that starts fast and slows into place, for a slide in.
---@param progress number 0 to 1.
---@return number
local function easeOut(progress)
    return 1 - easeIn(1 - progress)
end

--- How a setting's animation looks partway through: the display's opacity,
--- how far it's moved from its place, and how bright a flash over it is.
---@param setting AnimationSetting
---@param eventID AuraEventID What it's playing for: Fade and Slide play in for "show" and out otherwise.
---@param progress number 0 at the start to 1 at the end.
---@return number alpha 0 (invisible) to 1.
---@return integer offsetX Right of its place.
---@return integer offsetY Below its place.
---@return number flash How strongly the flash overlay shows, 0 (not at all) to 1 (its colour's full alpha).
function animations.Sample(setting, eventID, progress)
    local kind = setting.kind
    local count = setting.count or animations.DEFAULT_COUNT
    if kind == "flash" then
        -- Each blink comes on at its brightest and fades away.
        local blinkProgress = progress * count % 1
        return 1, 0, 0, 1 - blinkProgress
    end

    if kind == "pulse" then
        local depth = 0.5 - 0.5 * math.cos(2 * math.pi * count * progress)
        return 1 - (1 - PULSE_DIM_ALPHA) * depth, 0, 0, 0
    end

    if kind == "shake" then
        local swing = math.sin(2 * math.pi * SHAKES * progress)
        return 1, round(SHAKE_DISTANCE * (1 - progress) * swing), 0, 0
    end

    local isAppearing = eventID == "show"
    local shown = isAppearing and progress or 1 - progress
    if kind ~= "slide" then
        return shown, 0, 0, 0
    end

    local away = isAppearing and 1 - easeOut(progress) or easeIn(progress)
    local side = SIDE_VECTORS[setting.side] or SIDE_VECTORS[animations.DEFAULT_SIDE]
    return shown, round(side.x * SLIDE_DISTANCE * away), round(side.y * SLIDE_DISTANCE * away), 0
end

return animations
