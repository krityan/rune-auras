-- Icon display: the source's icon (or a chosen one) with a swipe and value
-- texts. Cooldowns grey out while running and buffs while inactive, as on the
-- buff bar; for other sources the swipe covers what's missing, as on the orbs.

local Border = require("Auras/Displays/Parts/border")
local placement = require("Auras/Displays/Parts/placement")
local radialFlags = require("Auras/Displays/Parts/radial-flags")
local dataSources = require("Auras/Registries/data-sources")
local gameClock = require("GameData/Trackers/game-clock")
local TextNodes = require("Auras/Displays/Parts/text-nodes")
local gameApi = require("GameData/game-api")
local SourceIcon = require("Auras/Displays/Parts/source-icon")
local abilityQueue = require("GameData/Trackers/ability-queue")
local maths = require("Auras/Helpers/maths")
local rectangles = require("Auras/Displays/Parts/rectangles")
local scaling = require("Auras/Displays/Parts/scaling")
local iconOptions = require("Auras/Displays/Options/icon")

local clamp = maths.Clamp
local newRectangle = rectangles.Filled
local defaults = iconOptions.defaults

---@class Icon: Placed
---@field backing userdata
---@field backingColour integer The backing's colour while not greyed (see applyDimmed).
---@field sprite userdata The icon.
---@field frame Border? Made when it first has a thickness.
---@field greySprite userdata? Optional parts, made when first used (see ensurePart).
---@field objectSprite userdata?
---@field iconSpriteID integer? The sprite shown, from the source's details or chosen (see showIcon).
---@field object integer? The item icon shown, if any.
---@field chosenSprite integer|userdata? The sprite chosen in place of the source's icon (see iconOptions.ChosenIcon), or PogDog's image (see pogDogImage).
---@field chosenItem integer? The item chosen in place of the source's icon.
---@field radial userdata?
---@field wipe userdata?
---@field queueRing userdata? The queue effect's still ring (see SetQueueEffect), made when it first shows.
---@field queueArc userdata? The queue effect's turning arc, over the ring.
---@field hasArcImage boolean? Whether the arc has its image yet (see ensureQueueParts).
---@field showQueued boolean Whether it shows the queue effect (IconOptions.showQueued).
---@field texts TextNodes
local Icon = {}
Icon.__index = Icon
placement.Mixin(Icon)

local MIN_SIZE, MAX_SIZE = iconOptions.limits.minSize, iconOptions.limits.maxSize
local MAX_BORDER = iconOptions.limits.maxBorder
-- An easter egg: the name, in any case, that shows PogDog's image
-- (resources/DataSourceIcons/PogDog.png) as the icon.
local POGDOG_NAME = "pogdog"
local POGDOG_FOLDER, POGDOG_IMAGE = "DataSourceIcons", "PogDog"
-- The border leaves at least this much icon inside it.
local MIN_INNER_SIZE = 4

local NORMAL_TINT = 0xFFFFFFFF
-- Fallback for icons with no grey image: darken, as sprites can be tinted
-- but not desaturated.
local DIMMED_TINT = 0x6E6E6EFF
local CHANNEL_BITS = 0xFF
local CHANNEL_MAX = 255
-- A rise in the time left bigger than this is a new or refreshed cooldown,
-- so the radial restarts.
local RADIAL_RESTART_SECONDS = 0.5
-- When the radial's time left (endValue - curValue) and the source's
-- differ by more than this, e.g. a buff being extended, it's restarted to
-- match. Only when it can start partway: otherwise each restart would sweep
-- from full again.
local RADIAL_DRIFT_SECONDS = 0.5
-- A change in the timer's total bigger than this (a buff extended by a
-- tick adds 0.6s) restarts it partway too, so the swipe follows extensions
-- tick by tick.
local RADIAL_TOTAL_EPSILON = 0.05
-- A radial drawn by hand, for values that aren't seconds (stacks,
-- resources), runs from 0 to this, not timed: it draws what's left of the
-- way round, so curValue is the part not covered (as the Orb's radial fill).
local RADIAL_BY_HAND_END = 1
-- With no data (e.g. a cooldown that can't be timed yet), show the plain
-- icon rather than a placeholder.
local EMPTY_TEXT = ""
-- Shown for a source with no icon of either kind.
local PLACEHOLDER_SPRITE = gameApi.Sprite("RS3_ICON_INFO_21PX_2")
local DEGREES_PER_TURN = 360
-- The queue effect's arc image: a copy of the game's arc sprite with each
-- pixel's light as its opacity.
local QUEUE_ARC_FOLDER, QUEUE_ARC_IMAGE = "QueueEffect", "glow_" .. abilityQueue.ARC_SPRITE

--- Two 0xRRGGBBAA colours multiplied channel by channel, so a darkened icon
--- keeps its tint.
---@param first integer
---@param second integer
---@return integer
local function multiplyColours(first, second)
    local result = 0
    for shift = 0, 24, 8 do
        local channel = ((first >> shift) & CHANNEL_BITS) * ((second >> shift) & CHANNEL_BITS) // CHANNEL_MAX
        result = result | (channel << shift)
    end

    return result
end

--- Sets the sprite the radial reveals. maskSprite itself is read-only, but
--- the SpriteData it returns is live.
---@param radial userdata
---@param spriteID integer
local function setMaskSprite(radial, spriteID)
    radial.maskSprite.spriteID = spriteID
end

--- Masks the radial with one of our images.
---@param radial userdata
---@param image userdata
local function setMaskImage(radial, image)
    radial.maskSprite.sprite = image
end

--- Masks the radial with the icon's sprite or image, or for an item icon,
--- which has no sprite id, with a plain square (resources/Shapes/pixel.png),
--- so it sweeps the whole square.
---@param radial userdata
---@param spriteID integer|userdata? A sprite id or one of our images; nil for an item icon.
---@return boolean masked false if the image or square couldn't be used.
local function maskRadial(radial, spriteID)
    if dataSources.IsImageIcon(spriteID) then
        return pcall(setMaskImage, radial, spriteID)
    end

    if spriteID ~= nil then
        setMaskSprite(radial, spriteID)
        return true
    end

    local square = gameApi.ResourceImage("Shapes", "pixel")
    return square ~= nil and pcall(setMaskImage, radial, square)
end

--- PogDog's image, for an aura named after it.
---@param aura Aura
---@return userdata? image nil for any other name, or until a plugin refresh has loaded it.
local function pogDogImage(aura)
    if aura.name:lower() ~= POGDOG_NAME then
        return nil
    end

    return gameApi.ResourceImage(POGDOG_FOLDER, POGDOG_IMAGE)
end

--- Assigns an image to a sprite, for pcall: a Plugin.resources image may
--- not be loaded yet (e.g. after a deploy, before a refresh), and without it
--- the icon falls back to the darkening tint.
---@param sprite userdata
---@param image userdata
local function setSpriteImage(sprite, image)
    sprite.sprite = image
end

local RADIAL_AUTOMATIC = radialFlags.AUTOMATIC
local RADIAL_REVERSE = radialFlags.REVERSE
local RADIAL_FLIP_HORIZONTAL = radialFlags.FLIP_HORIZONTAL

--- Creates an icon for an aura. Its border and optional parts are made when
--- first used (see ensurePart), to save interface parts. If it hits their limit
--- partway, the root goes with whatever was made, and the error is raised again.
---@param parent userdata
---@param aura IconOptions
---@param groupPoint GroupPoint?
---@return Icon
function Icon.new(parent, aura, groupPoint)
    local self = setmetatable({ parent = parent, groupPoint = groupPoint }, Icon)

    self.root = ui.Layer.new(parent)
    local ok, problem = pcall(function()
        self.backing = newRectangle(self.root, aura.backgroundColour or defaults.backgroundColour)
        self.backing:SetPos(0, 0)
        self.sprite = ui.Sprite.new(self.root)
        self.sprite:SetPos(0, 0)
        self.sprite.clickthrough = true
        -- Value texts, beside the root so they aren't clipped to the icon.
        self.texts = TextNodes.new(parent)
        self.overlay = self.texts

        self:bindDrag()
        self:Apply(aura)
    end)
    if not ok then
        self:destroyOutline()
        self.root:Destroy()

        if self.texts ~= nil then
            self.texts:Destroy()
        end

        error(problem, 0)
    end

    return self
end

--- A hidden sprite that lets clicks through.
---@param root userdata
---@return userdata
local function newHiddenSprite(root)
    local sprite = ui.Sprite.new(root)
    sprite.clickthrough = true
    sprite.hidden = true
    return sprite
end

-- How each optional part is made: the grey copy (shown instead of the icon
-- while dimmed, when there is one), an item icon's sprite, then the
-- radial and the wipe over them, and the queue effect's ring and arc over
-- everything, as on the action bar.
local PARTS = {
    greySprite = newHiddenSprite,
    objectSprite = function(root)
        local sprite = newHiddenSprite(root)
        sprite.associatedObjectQuantityMode = ui.ObjectQuantityDisplayMode.NEVER
        return sprite
    end,
    radial = function(root)
        local radial = ui.RadialProgressOverlay.new(root)
        radial.clickthrough = true
        radial.hidden = true
        return radial
    end,
    wipe = function(root)
        local wipe = newRectangle(root, 0)
        wipe.hidden = true
        return wipe
    end,
    queueRing = newHiddenSprite,
    queueArc = newHiddenSprite,
}
-- Stacking order, bottom first.
local PART_ORDER = { "greySprite", "objectSprite", "radial", "wipe", "queueRing", "queueArc" }
-- The parts that cover the icon inside the border.
local ICON_COVERING_PARTS = { "greySprite", "objectSprite", "radial", "queueRing", "queueArc" }
local COVERS_ICON = {}
for _, name in ipairs(ICON_COVERING_PARTS) do
    COVERS_ICON[name] = true
end

--- Places a part over the icon, inside the border. Parts are sized before
--- an image or mask is assigned to them, as they were when made up front:
--- assigned to a part still 0 by 0, the grey copy drew nothing (a black
--- box) and the radial no swipe, in game.
---@param part userdata
---@private
function Icon:coverIcon(part)
    part:SetPos(self.inset, self.inset)
    part:SetSize(self.innerSize, self.innerSize)
end

--- An optional part, made the first time it's needed. Made last, it's on
--- top of everything, so the parts above it in PART_ORDER are brought back
--- over it. Ones made this frame ignore that, so it's done again on the
--- next frame too (RaiseParts, called by the aura manager).
---@param name string A PARTS key.
---@return userdata part
---@private
function Icon:ensurePart(name)
    if self[name] ~= nil then
        return self[name]
    end

    self[name] = PARTS[name](self.root)

    if COVERS_ICON[name] then
        self:coverIcon(self[name])
    end

    local isAbove = false
    for _, partName in ipairs(PART_ORDER) do
        if partName == name then
            isAbove = true
        elseif isAbove and self[partName] ~= nil then
            self[partName]:MoveToFront()
        end
    end

    self.partsMade = true
    return self[name]
end

--- Puts everything over the backing back in order (the icon, its border,
--- then the optional parts in PART_ORDER), after a part was made or shown
--- again. The aura manager calls it next frame (see partsMade).
function Icon:RaiseParts()
    if not self.partsMade then
        return
    end

    self.partsMade = false
    self.sprite:MoveToFront()

    if self.frame ~= nil then
        self.frame.outline:MoveToFront()
    end

    for _, partName in ipairs(PART_ORDER) do
        if self[partName] ~= nil then
            self[partName]:MoveToFront()
        end
    end
end

--- Shows or hides a part. A part shown again loses its place in the stack,
--- so the parts are put back in order next frame (RaiseParts).
---@param part userdata?
---@param shown boolean
---@private
function Icon:showPart(part, shown)
    if part == nil then
        return
    end

    local wasHidden = part.hidden == true
    part.hidden = not shown

    if shown and wasHidden then
        self.partsMade = true
    end
end

--- Sizes the square and its border, with the icon inset by the border's
--- thickness. The border is only made once it has a thickness.
---@param aura IconOptions
---@param scale number Its group scale (see scaling.Of).
---@private
function Icon:layoutFrame(aura, scale)
    local size = scaling.Size(clamp(aura.width or defaults.width, MIN_SIZE, MAX_SIZE), scale)
    self.width, self.height = size, size
    self.root:SetSize(size, size)
    self.backing:SetSize(size, size)
    local border = scaling.Border(clamp(aura.borderThickness or defaults.borderThickness, 0, MAX_BORDER), scale)
    border = clamp(border, 0, math.max(0, (size - MIN_INNER_SIZE) // 2))
    local inner = size - border * 2
    self.inset, self.innerSize = border, inner

    if self.frame == nil and border > 0 then
        self.frame = Border.new(self.root, aura.borderColour)
    end

    if self.frame ~= nil then
        self.frame:Layout(size, size, border)
        self.frame:SetColour(aura.borderColour)
    end

    self.sprite:SetPos(border, border)
    self.sprite:SetSize(inner, inner)

    for _, name in ipairs(ICON_COVERING_PARTS) do
        if self[name] ~= nil then
            self:coverIcon(self[name])
        end
    end
end

--- Shows an icon: a sprite, or an item, or the placeholder when it has
--- neither, and notes the grey copy if there is one.
---@param spriteID integer|userdata? A sprite id or one of our images.
---@param objectID integer?
---@return integer|userdata? shownSprite The sprite or image shown; nil for an item icon.
---@private
function Icon:showIcon(spriteID, objectID)
    self.iconSpriteID = spriteID
    local sprite = spriteID
    if sprite == nil and objectID == nil then
        sprite = PLACEHOLDER_SPRITE
    end

    SourceIcon.ShowSprite(self.sprite, sprite)
    self:showPart(self.sprite, sprite ~= nil)

    if objectID ~= nil then
        self:ensurePart("objectSprite")
    end

    if objectID ~= self.object then
        self.object = objectID

        if self.objectSprite ~= nil then
            SourceIcon.ShowObject(self.objectSprite, objectID)
        end
    end

    self:showPart(self.objectSprite, objectID ~= nil)
    local grey = dataSources.GreyIcon(spriteID)
    if grey ~= nil then
        self:ensurePart("greySprite")
    end

    self.hasGrey = grey ~= nil and pcall(setSpriteImage, self.greySprite, grey)
    return sprite
end

--- The icon to show: the one chosen in the editor, if any, otherwise the source's icon.
---@param spriteID integer|userdata? The source's sprite or image.
---@param objectID integer? The source's item.
---@return integer|userdata? spriteID
---@return integer? objectID
---@private
function Icon:shownIcon(spriteID, objectID)
    if self.chosenSprite == nil and self.chosenItem == nil then
        return spriteID, objectID
    end

    return self.chosenSprite, self.chosenItem
end

--- Sets up the swipe the source can be drawn with (see DrawnSwipe).
---@param aura IconOptions
---@param source DataSource?
---@param sprite integer|userdata? The sprite or image shown (see showIcon).
---@private
function Icon:applySwipe(aura, source, sprite)
    self.swipeStyle = iconOptions.DrawnSwipe(aura.swipeStyle, source)

    if self.swipeStyle == "radial" then
        self:ensurePart("radial")

        if not maskRadial(self.radial, sprite) then
            self.swipeStyle = "linear"
        end
    end

    if self.swipeStyle == "linear" then
        self:ensurePart("wipe")
    end

    if self.wipe ~= nil then
        self.wipe.rgba = aura.swipeColour
    end

    if self.radial ~= nil then
        self.radial.rgba = aura.swipeColour
    end

    local invertSwipe = aura.invertSwipe == true
    local anticlockwise = aura.swipeAnticlockwise == true
    if invertSwipe ~= self.invertSwipe or anticlockwise ~= self.swipeAnticlockwise then
        self.invertSwipe, self.swipeAnticlockwise = invertSwipe, anticlockwise
        -- The direction is a Start flag, so a running radial must restart.
        self:stopRadial()
    end

    self.wipeDirection = aura.wipeDirection or defaults.wipeDirection
end

--- Restyles and places the icon from its aura. A running radial keeps
--- going: restarting it would sweep from full again.
---@param aura IconOptions
function Icon:Apply(aura)
    local source = dataSources.ForAura(aura)
    local timed = source ~= nil and source.timed == true
    local scale = scaling.Of(self)
    self:layoutFrame(aura, scale)
    self.texts:Apply(aura.texts, self.width, self.height, timed, scale)
    self:place(aura)

    -- A cooldown is "on" while running; a buff or channel is active.
    self.isCooldown = source ~= nil and source.state == "cooldown"
    self.isBuff = source ~= nil and source.state == "active"
    -- Values in seconds (cooldowns, timed buffs, channels), which the radial
    -- can time itself; any other value's radial is drawn by hand.
    local radialByHand = source ~= nil and not source.timed
    if aura.source ~= self.source or radialByHand ~= self.radialByHand then
        self.source, self.radialByHand = aura.source, radialByHand
        -- A running radial is timed to the old source's cooldown.
        self:stopRadial()
        self.radialRemaining = nil
    end

    -- From the details, which can differ from the source's icon (see SetDetails).
    local spriteID, objectID = nil, nil
    if source ~= nil then
        spriteID, objectID = select(2, dataSources.Details(source.id))
    end

    self.chosenSprite, self.chosenItem = iconOptions.ChosenIcon(aura)
    local pogDog = pogDogImage(aura)
    if pogDog ~= nil then
        self.chosenSprite, self.chosenItem = pogDog, nil
    end

    local sprite = self:showIcon(self:shownIcon(spriteID, objectID))
    self:applySwipe(aura, source, sprite)

    self.tint = aura.iconColour or NORMAL_TINT
    self.dimWhileActive = aura.dimWhileActive ~= false
    self.desaturate = aura.desaturate == true
    self.hideWhileInactive = aura.hideWhileInactive == true
    self.hideWhileActive = aura.hideWhileActive == true
    self.showActiveBelow = tonumber(aura.showActiveBelow) or 0
    self.showQueued = aura.showQueued == true

    if not self.showQueued then
        self:hideQueueEffect()
    end

    self:setMovable(aura.unlocked)
    -- Coloured by applyDimmed, which the redraw calls.
    self.backingColour = aura.backgroundColour or defaults.backgroundColour

    -- Layout changed, so redraw everything.
    self.wipeLength, self.dimmed, self.rootHidden = nil, nil, nil
    self:redraw()
end

--- The source's name, for $name, and its icon, which can change while it
--- runs (the quiver's ammo, also named for $ammo; the worn weapon's
--- special; whatever is being channelled). Called every frame. A chosen
--- icon stays in place of the source's icon.
---@param name string?
---@param spriteID integer|userdata? A sprite id or one of our images.
---@param objectID integer?
---@param ammo string? For $ammo.
---@param info TextInfo? For the target's fields and an ability's keybind.
function Icon:SetDetails(name, spriteID, objectID, ammo, info)
    spriteID, objectID = self:shownIcon(spriteID, objectID)

    if spriteID ~= self.iconSpriteID or objectID ~= self.object then
        local sprite = self:showIcon(spriteID, objectID)

        -- If the square can't mask it, the radial keeps its old mask until
        -- the next Apply falls back to the wipe.
        if self.swipeStyle == "radial" and self.radial ~= nil then
            maskRadial(self.radial, sprite)
        end

        -- The grey copy may have changed with it.
        self.dimmed = nil
        self:redraw()
    end

    if name ~= self.name or ammo ~= self.ammo or info ~= self.info then
        self.name, self.ammo, self.info = name, ammo, info
        self:redraw()
    end
end

--- Shows the source's values.
---@param curr number?
---@param max number?
---@param fillCurr number? A smoothed current value, used only for the swipe; the text always shows curr.
---@param stacks number? A buff's stacks, or an ability's charges ready (for $stacks/$charges; an ability with a charge left isn't dimmed).
function Icon:SetValue(curr, max, fillCurr, stacks)
    -- Only the linear wipe and a radial drawn by hand draw the smoothed
    -- value; a timed radial animates itself, so for it a new fillCurr alone
    -- isn't worth a redraw.
    local drawsFill = self.swipeStyle == "linear" or (self.swipeStyle == "radial" and self.radialByHand)
    local fillChanged = fillCurr ~= self.fillCurr and drawsFill
    self.fillCurr = fillCurr
    local unchanged = curr == self.curr and max == self.max and stacks == self.stacks and not fillChanged
    if unchanged then
        -- A running radial is still checked against the source once a server
        -- tick, even while the shown value stands still (e.g. a buff held up
        -- by extensions), so the swipe can't run ahead unnoticed.
        local isTimedRadial = self.radialRunning and not self.radialByHand
        if isTimedRadial and gameClock.ServerTicks() ~= self.radialCheckedTick then
            self:redraw()
        end

        return
    end

    self.curr, self.max, self.stacks = curr, max, stacks
    self:redraw()
end

--- Whether the value is running (a cooldown on cooldown, a buff up), and
--- how much of the icon the linear wipe covers.
---@param ratio number swipe value / max, 0 to 1.
---@return boolean active
---@return number wipeRatio 0 to 1.
---@private
function Icon:wipeFor(ratio)
    local curr = self.curr
    local isRunning = curr ~= nil and curr > 0
    if self.isCooldown then
        -- Shrinks from the top down as the time runs out, or grows when
        -- inverted (but stays clear once ready).
        return isRunning, (self.invertSwipe and isRunning) and 1 - ratio or ratio
    end

    if self.isBuff then
        -- Grows as the buff's time runs out (or shrinks, inverted).
        local wipeRatio = isRunning and (self.invertSwipe and ratio or 1 - ratio) or 0
        return isRunning, wipeRatio
    end

    -- Other values: covers what's missing, or what's left when inverted.
    return false, curr == nil and 0 or (self.invertSwipe and ratio or 1 - ratio)
end

--- Whether a buff's hide options hide it now. Shown while unlocked whatever
--- the options, so it can still be moved.
---@param active boolean
---@return boolean
---@private
function Icon:hiddenByOptions(active)
    if not self.isBuff or self.movable then
        return false
    end

    if not active then
        return self.hideWhileInactive
    end

    if not self.hideWhileActive then
        return false
    end

    local below = self.showActiveBelow
    local isRunningOut = below > 0 and self.curr <= below
    return not isRunningOut
end

--- Whether the icon is greyed now. A cooldown is greyed while running, a
--- buff while it's not. An ability recharging a charge while it still has
--- one (Surge) is usable, so it isn't greyed; its swipe and text still show
--- the recharge.
---@param active boolean
---@return boolean
---@private
function Icon:isDimmed(active)
    local hasChargeLeft = self.isCooldown and self.stacks ~= nil and self.stacks > 0
    local dimmed = self.dimWhileActive and active and not hasChargeLeft
    if self.isBuff then
        dimmed = self.dimWhileActive and not active
    end

    return dimmed or self.desaturate
end

--- Greys or ungreys the icon: swaps to the true greyscale copy when there is
--- one, otherwise darkens it. The tint applies either way. The backing goes
--- grey with it, as it shows through an icon's transparent parts.
---@param dimmed boolean
---@private
function Icon:applyDimmed(dimmed)
    self.backing.rgba = dimmed and maths.GreyColour(self.backingColour) or self.backingColour

    local tint = self.tint
    local darkened = multiplyColours(tint, DIMMED_TINT)
    if self.hasGrey then
        self:showPart(self.greySprite, dimmed)
        self.greySprite.rgba = tint
        self:showPart(self.sprite, not dimmed)
        self.sprite.rgba = tint
    else
        self:showPart(self.greySprite, false)
        self.sprite.rgba = dimmed and darkened or tint
    end

    if self.objectSprite ~= nil then
        self.objectSprite.rgba = dimmed and darkened or tint
    end
end

--- Draws the current values: swipe, hiding, greying and texts.
---@private
function Icon:redraw()
    local curr, max = self.curr, self.max
    local swipeCurr = self.fillCurr or curr
    local ratio = 0
    if swipeCurr ~= nil and max ~= nil and max > 0 then
        ratio = clamp(swipeCurr / max, 0, 1)
    end

    local active, wipeRatio = self:wipeFor(ratio)
    local wipeLength = self.swipeStyle == "linear" and math.floor(self.innerSize * wipeRatio + 0.5) or 0
    if wipeLength ~= self.wipeLength and self.wipe ~= nil then
        self.wipeLength = wipeLength
        self:placeWipe(wipeLength)
        self:showPart(self.wipe, wipeLength > 0)
    end

    if self.radialByHand then
        -- Covers what the linear wipe would.
        self:drawRadialByHand(wipeRatio)
    else
        -- Only a running timer gives an unrounded value; Electrified's stacks
        -- (BuffEntry.stacksWhileUntimed) don't, and would sweep as seconds.
        self:updateRadial(self.fillCurr, max, active)
    end

    self:setHidden(self:hiddenByOptions(active))

    local dimmed = self:isDimmed(active)
    if dimmed ~= self.dimmed then
        self.dimmed = dimmed
        self:applyDimmed(dimmed)
    end

    -- Each text only reformats when its values change (see
    -- TextNodes:SetValues); a ready cooldown or inactive buff blanks those
    -- set to hide then.
    local ready = (self.isCooldown or self.isBuff) and not active
    self.texts:SetValues(curr, max, self.stacks, self.name, self.ammo, self.info, true, EMPTY_TEXT, ready)
end

--- Places the linear wipe against the edge its direction covers from.
---@param length integer How far it reaches across the icon, in pixels.
---@private
function Icon:placeWipe(length)
    local inset, inner = self.inset, self.innerSize
    local direction = self.wipeDirection
    -- Where a wipe from the right or bottom edge starts.
    local farStart = inset + inner - length
    if direction == "right" then
        self.wipe:SetPos(inset, inset)
        self.wipe:SetSize(length, inner)
    elseif direction == "left" then
        self.wipe:SetPos(farStart, inset)
        self.wipe:SetSize(length, inner)
    elseif direction == "down" then
        self.wipe:SetPos(inset, inset)
        self.wipe:SetSize(inner, length)
    else
        self.wipe:SetPos(inset, farStart)
        self.wipe:SetSize(inner, length)
    end
end

--- Hides the radial so the next update starts it afresh if it's needed.
---@private
function Icon:stopRadial()
    self.radialRunning = false

    if self.radial ~= nil then
        self.radial.hidden = true
    end
end

--- How much time the running radial thinks is left.
---@param radial userdata
---@return number seconds
local function radialLeft(radial)
    return radial.endValue - radial.curValue
end

--- Starts the radial over the source's whole timer, then moves it on to now,
--- so the swipe matches the value instead of sweeping from full. Once started,
--- it counts up in real seconds by itself (AUTOMATIC).
---@param remaining number Seconds left.
---@param total number? The timer's length.
---@param flags integer Start flags.
---@private
function Icon:startRadial(remaining, total, flags)
    if total == nil or total < remaining then
        total = remaining
    end

    self.radial:Start(0, total, flags)
    self.radialTotal = total
    local done = total - remaining
    if done > 0 then
        self.radial.curValue = done
        self.radialPartial = math.abs(radialLeft(self.radial) - remaining) < RADIAL_DRIFT_SECONDS

        if not self.radialPartial then
            -- Can't start partway: run over what's left instead.
            self.radial:Start(0, remaining, flags)
        end
    end
end

--- Whether a running radial needs restarting: the time left jumped up (a new
--- or refreshed timer), or, for one that can start partway, it drifted or the
--- timer's length changed. Drift is checked just after a server tick, as
--- between ticks the value is extrapolated and lag would look like drift.
---@param remaining number
---@param total number?
---@param jumpedUp boolean
---@param isNewTick boolean
---@return boolean
---@private
function Icon:radialNeedsRestart(remaining, total, jumpedUp, isNewTick)
    if jumpedUp then
        return true
    end

    -- radialPartial is nil until a partway start has been tried; a drift
    -- restart is how it gets tried.
    if self.radialPartial == false or not isNewTick then
        return false
    end

    local drifted = math.abs(radialLeft(self.radial) - remaining) > RADIAL_DRIFT_SECONDS
    local totalChanged = total ~= nil and self.radialTotal ~= nil
        and math.abs(total - self.radialTotal) > RADIAL_TOTAL_EPSILON
    return drifted or totalChanged
end

--- Starts the radial when a timer begins (or is refreshed) and lets it
--- animate itself; hides it once the value runs out.
---@param remaining number? Seconds left, unrounded; nil when no timer is running.
---@param total number?
---@param active boolean
---@private
function Icon:updateRadial(remaining, total, active)
    if self.swipeStyle ~= "radial" or self.radial == nil or not active or remaining == nil then
        if self.radialRunning then
            self.radialRunning = false
            self.radial.hidden = true
        end

        self.radialRemaining = nil
        return
    end

    local jumpedUp = self.radialRemaining ~= nil and remaining > self.radialRemaining + RADIAL_RESTART_SECONDS
    self.radialRemaining = remaining
    -- Noted even when the drift check is skipped, so SetValue only redraws
    -- for it once a tick.
    local serverTick = gameClock.ServerTicks()
    local isNewTick = serverTick ~= self.radialCheckedTick
    self.radialCheckedTick = serverTick

    if self.radialRunning and not self:radialNeedsRestart(remaining, total, jumpedUp, isNewTick) then
        return
    end

    -- A cooldown's dark slice shows what's left; a buff's shows what's gone.
    local coversLeft = self.isCooldown ~= self.invertSwipe
    -- The slice is drawn clockwise from the top, so its edge turns clockwise
    -- as what's gone grows, and anticlockwise as what's left shrinks; the
    -- flip draws it anticlockwise, turning the edge the other way.
    local flipped = coversLeft ~= self.swipeAnticlockwise
    local flags = RADIAL_AUTOMATIC
    if coversLeft then
        flags = flags | RADIAL_REVERSE
    end

    if flipped then
        flags = flags | RADIAL_FLIP_HORIZONTAL
    end

    self:startRadial(remaining, total, flags)
    self.radialRunning = true
    self:showPart(self.radial, true)
end

--- Draws the radial by hand over part of the icon, for a value that isn't
--- seconds (see RADIAL_BY_HAND_END). It's started once, and again only
--- when its direction changes, as that's a Start flag.
---@param coverRatio number How much of the icon it covers, 0 to 1.
---@private
function Icon:drawRadialByHand(coverRatio)
    if self.swipeStyle ~= "radial" or self.radial == nil then
        if self.radialRunning then
            self:stopRadial()
        end

        return
    end

    local flags = self.swipeAnticlockwise and RADIAL_FLIP_HORIZONTAL or 0
    if not self.radialRunning or flags ~= self.radialByHandFlags then
        self.radial:Start(0, RADIAL_BY_HAND_END, flags)
        self.radialByHandFlags = flags
        self.radialRunning = true
    end

    self.radial.curValue = (1 - coverRatio) * RADIAL_BY_HAND_END
    self:showPart(self.radial, coverRatio > 0)
end

--- Makes the queue effect's ring and arc the first time it shows, giving
--- each what it draws once placed: one given it while still 0 by 0 can draw
--- nothing (see coverIcon). The ring is the game's sprite, which the game
--- draws with ordinary transparency too. The arc is our image: the game
--- draws its arc so it only adds light, which plugins can't, and its own
--- sprite drawn with ordinary transparency looks dull. The client may not
--- have found the image yet, so it's tried again each time until it has.
---@private
function Icon:ensureQueueParts()
    if self.queueRing == nil then
        SourceIcon.ShowSprite(self:ensurePart("queueRing"), abilityQueue.RING_SPRITE)
    end

    if not self.hasArcImage then
        local arc = self:ensurePart("queueArc")
        local image = gameApi.ResourceImage(QUEUE_ARC_FOLDER, QUEUE_ARC_IMAGE)
        self.hasArcImage = image ~= nil and pcall(setSpriteImage, arc, image)
    end
end

--- Draws the action bar's queue effect over the icon as the game shows it
--- over the ability's slot (see abilityQueue.Effect), or hides it: the
--- game's ring, drawn as the game draws it (its dark shading shows), and
--- the arc turning over it, so the shading doesn't dull it. Does nothing
--- unless the aura shows it (IconOptions.showQueued).
---@param alpha number? 0 to 1; nil or 0 hides it.
---@param rotation number? The game's arc's, in turns (0 to 1).
function Icon:SetQueueEffect(alpha, rotation)
    local shown = self.showQueued and alpha ~= nil and alpha > 0
    if not shown then
        self:hideQueueEffect()
        return
    end

    self:ensureQueueParts()
    self:showPart(self.queueRing, shown)
    self:showPart(self.queueArc, shown)
    self.queueRing.alpha, self.queueArc.alpha = alpha, alpha
    -- Set in degrees, though the game's own sprite reads back in turns.
    self.queueArc.rotationDegrees = (rotation or 0) * DEGREES_PER_TURN
end

--- Hides the queue effect, if it was ever shown.
---@private
function Icon:hideQueueEffect()
    local shown = false
    self:showPart(self.queueRing, shown)
    self:showPart(self.queueArc, shown)
end

--- Destroys the icon and everything in it.
function Icon:Destroy()
    self:destroyOutline()
    self.root:Destroy()
    self.root = nil
    self.texts:Destroy()
end

return Icon
