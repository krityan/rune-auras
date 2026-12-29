-- Bar display: a bar filled to curr/max from any edge, with value texts (text
-- nodes), an optional source icon at one end, optional tick marks (one per
-- 0.6s server tick, for sources timed in seconds) and an optional texture.

local Border = require("Auras/Displays/Parts/border")
local placement = require("Auras/Displays/Parts/placement")
local SourceIcon = require("Auras/Displays/Parts/source-icon")
local TextureLayer = require("Auras/Displays/Parts/texture-layer")
local dataSources = require("Auras/Registries/data-sources")
local gameClock = require("GameData/Trackers/game-clock")
local TextNodes = require("Auras/Displays/Parts/text-nodes")
local textTemplate = require("Auras/Helpers/text-template")
local maths = require("Auras/Helpers/maths")
local rectangles = require("Auras/Displays/Parts/rectangles")
local scaling = require("Auras/Displays/Parts/scaling")
local barOptions = require("Auras/Displays/Options/bar")
local iconOptions = require("Auras/Displays/Options/icon")
local growDirections = require("Auras/Helpers/grow-directions")

local clamp = maths.Clamp
local newRectangle = rectangles.Filled
local defaults = barOptions.defaults

---@class Bar: Placed
---@field body userdata Everything but the icon, beside the icon if shown.
---@field background userdata
---@field fill userdata
---@field frame Border? Made when it first has a thickness.
---@field icon SourceIcon? Made when first shown.
---@field tickLayer userdata? Made with the first tick.
---@field ticks userdata[] Tick marks, made as needed and reused.
---@field textureLayer TextureLayer Over the fill only (see layoutFill), under the ticks.
---@field texts TextNodes
local Bar = {}
Bar.__index = Bar
placement.Mixin(Bar)

local MIN_WIDTH, MAX_WIDTH = barOptions.limits.minWidth, barOptions.limits.maxWidth
local MIN_HEIGHT, MAX_HEIGHT = barOptions.limits.minHeight, barOptions.limits.maxHeight
local MAX_BORDER = barOptions.limits.maxBorder
-- The border leaves at least this much bar inside it.
local MIN_INNER_HEIGHT = 2
local SECONDS_PER_TICK = gameClock.SECONDS_PER_SERVER_TICK
-- Tick marks closer than this (in pixels) would blur together, so none are
-- drawn; and never more than this many.
local MIN_TICK_SPACING = 4
local MAX_TICKS = 100
local TICK_WIDTH = 1
-- The bar's body beside an icon is never narrower than this.
local MIN_BODY_WIDTH = 20

--- Creates a bar for an aura. Its border and icon are made when first used, to
--- save interface parts. If it hits their limit partway, the root goes with
--- whatever was made, and the error is raised again.
---@param parent userdata
---@param aura BarOptions
---@param groupPoint GroupPoint?
---@return Bar
function Bar.new(parent, aura, groupPoint)
    local self = setmetatable({ parent = parent, groupPoint = groupPoint }, Bar)

    self.root = ui.Layer.new(parent)
    local ok, problem = pcall(function()
        self.body = ui.Layer.new(self.root)
        self.body.clickthrough = true
        self.background = newRectangle(self.body, aura.backgroundColour)
        self.fill = newRectangle(self.body, aura.colour)
        self.textureLayer = TextureLayer.new(self.body)
        self.ticks = {}
        -- Laid out on the body (beside the icon), but drawn beside the root
        -- so they aren't clipped to the bar.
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

--- Sizes the root, and splits it into the icon (a square at one end) and
--- the body, which takes the rest.
---@param aura BarOptions
---@param scale number Its group scale (see scaling.Of).
---@private
function Bar:layoutIcon(aura, scale)
    self.width = scaling.Size(clamp(aura.width or defaults.width, MIN_WIDTH, MAX_WIDTH), scale)
    self.height = scaling.Size(clamp(aura.height or defaults.height, MIN_HEIGHT, MAX_HEIGHT), scale)
    self.root:SetSize(self.width, self.height)
    self.showIcon = aura.showIcon == true
    local minBodyWidth = scaling.Length(MIN_BODY_WIDTH, scale)
    local iconSize = self.showIcon and math.max(0, math.min(self.height, self.width - minBodyWidth)) or 0
    local iconOnRight = aura.iconSide == "right"
    self.bodyWidth = self.width - iconSize
    local iconOnLeft = self.showIcon and not iconOnRight
    self.overlayX = iconOnLeft and iconSize or 0
    self.body:SetPos(self.overlayX, 0)
    self.body:SetSize(self.bodyWidth, self.height)

    if self.tickLayer ~= nil then
        self.tickLayer:SetSize(self.bodyWidth, self.height)
    end

    if self.showIcon and self.icon == nil then
        self.icon = SourceIcon.new(self.root)
    end

    if self.icon ~= nil then
        self.icon:Layout(iconOnRight and self.bodyWidth or 0, 0, iconSize)
        self.icon:SetHidden(not self.showIcon)
    end
end

--- Restyles and places the bar from its aura.
---@param aura BarOptions
function Bar:Apply(aura)
    local scale = scaling.Of(self)
    self:layoutIcon(aura, scale)
    local border = scaling.Border(clamp(aura.borderThickness or defaults.borderThickness, 0, MAX_BORDER), scale)
    self.border = clamp(border, 0, math.max(0, (self.height - MIN_INNER_HEIGHT) // 2))
    self:layoutFrame()
    self:applyTexture(aura)
    self.fillDirection = iconOptions.WipeDirection(aura.fillDirection, defaults.fillDirection)
    self.fillAlongRow = growDirections.IsHorizontal(self.fillDirection)
    -- The frame or direction may have changed, so the next redraw places
    -- the fill again.
    self.fillLength = nil
    self.invertFill = aura.invertFill == true
    self.smoothFill = aura.smoothFill == true
    local source = dataSources.ForAura(aura)
    local timed = source ~= nil and source.timed == true
    self.texts:Apply(aura.texts, self.bodyWidth, self.height, timed, scale)
    self:place(aura)

    self.fill.rgba = aura.colour

    if self.frame ~= nil then
        self.frame:SetColour(aura.borderColour)
    end

    self.hideWhenEmpty = aura.hideWhenEmpty == true
    -- Ticks only mean something when max is a time in seconds.
    self.showTicks = aura.showTicks == true and timed
    self.tickColour = aura.tickColour or defaults.tickColour
    -- Laid out again for the new size and settings on the next redraw
    -- (false never matches a max, even no data's nil).
    self.ticksMax = false
    self:setMovable(aura.unlocked)
    self.background.rgba = aura.backgroundColour

    self:redraw()
end

--- Draws the aura's texture over the inside, within the border; layoutFill
--- then shows it only over the fill.
---@param aura BarOptions
---@private
function Bar:applyTexture(aura)
    local border = self.border
    local isRound = false
    local width, height = self.bodyWidth - border * 2, self.height - border * 2
    if self.textureLayer:Apply(aura.texture, isRound, border, border, width, height) then
        self.partsMade = true
    end
end

--- The frame after a part was made or shown again (see partsMade), puts
--- the parts back in order: the texture over the fill, then the ticks.
function Bar:RaiseParts()
    if not self.partsMade then
        return
    end

    self.partsMade = false
    self.textureLayer:Raise()

    if self.tickLayer ~= nil then
        self.tickLayer:MoveToFront()
    end
end

--- Places the border and the background inside it, making the border when
--- it first has a thickness. The fill is placed by redraw.
---@private
function Bar:layoutFrame()
    local width, height, border = self.bodyWidth, self.height, self.border
    if self.frame == nil and border > 0 then
        self.frame = Border.new(self.body, 0)
    end

    if self.frame ~= nil then
        self.frame:Layout(width, height, border)
    end

    self.background:SetPos(border, border)
    self.background:SetSize(width - border * 2, height - border * 2)
end

--- The source's name and icon, for $name and the bar's icon. Called every
--- frame; "Any channel" changes them with the channel.
---@param name string?
---@param spriteID integer|userdata? A sprite id or one of our images.
---@param objectID integer?
---@param ammo string? For $ammo.
---@param info TextInfo? For the target's fields and an ability's keybind.
function Bar:SetDetails(name, spriteID, objectID, ammo, info)
    if self.icon ~= nil then
        self.icon:Set(spriteID, objectID)
    end

    if name ~= self.name or ammo ~= self.ammo or info ~= self.info then
        self.name, self.ammo, self.info = name, ammo, info
        self:redraw()
    end
end

--- Makes the layer the ticks are drawn in. The texts are outside the bar,
--- over it, so ticks made later stay under them.
---@private
function Bar:makeTickLayer()
    self.tickLayer = ui.Layer.new(self.body)
    self.tickLayer.clickthrough = true
    self.tickLayer:SetSize(self.bodyWidth, self.height)
end

--- Lays one mark per server tick across the bar, along the way it fills,
--- when there's room for them.
---@param max number? The bar's max, in seconds.
---@private
function Bar:layoutTicks(max)
    local border = self.border
    local innerWidth, innerHeight = self.bodyWidth - border * 2, self.height - border * 2
    local length = self.fillAlongRow and innerWidth or innerHeight
    local count = 0
    if self.showTicks and max ~= nil and max > 0 then
        local segments = math.floor(max / SECONDS_PER_TICK + 0.5)
        local hasRoom = length / segments >= MIN_TICK_SPACING
        if segments > 1 and segments <= MAX_TICKS and hasRoom then
            count = segments - 1

            if self.tickLayer == nil then
                self:makeTickLayer()
            end

            for index = 1, count do
                local tick = self.ticks[index]
                if tick == nil then
                    tick = newRectangle(self.tickLayer, self.tickColour)
                    self.ticks[index] = tick
                end

                tick.rgba = self.tickColour
                -- Evenly spaced, so the same from either end.
                local along = border + math.floor(length * index / segments)
                if self.fillAlongRow then
                    tick:SetPos(along, border)
                    tick:SetSize(TICK_WIDTH, innerHeight)
                else
                    tick:SetPos(border, along)
                    tick:SetSize(innerWidth, TICK_WIDTH)
                end

                tick.hidden = false
            end
        end
    end

    for index = count + 1, #self.ticks do
        self.ticks[index].hidden = true
    end
end

--- Shows the source's values.
---@param curr number?
---@param max number?
---@param fillCurr number? A smoothed current value, used only for the fill (with Smooth fill on); the text always shows curr.
---@param stacks number? For $stacks.
function Bar:SetValue(curr, max, fillCurr, stacks)
    if not self.smoothFill then
        fillCurr = nil
    end

    if curr == self.curr and max == self.max and fillCurr == self.fillCurr and stacks == self.stacks then
        return
    end

    self.curr, self.max, self.fillCurr, self.stacks = curr, max, fillCurr, stacks
    self:redraw()
end

--- How long the fill is at a ratio, along the way it fills.
---@param ratio number 0 to 1.
---@return integer
---@private
function Bar:fillLengthFor(ratio)
    local border = self.border
    local length = self.fillAlongRow and self.bodyWidth - border * 2 or self.height - border * 2
    return math.floor(length * ratio + 0.5)
end

--- Sizes the fill and puts it against the edge it grows from.
---@param fillLength integer
---@private
function Bar:layoutFill(fillLength)
    local border = self.border
    local innerWidth, innerHeight = self.bodyWidth - border * 2, self.height - border * 2
    local backwards = growDirections.IsBackwards(self.fillDirection)
    local x, y = border, border
    local width, height = innerWidth, fillLength
    if self.fillAlongRow then
        width, height = fillLength, innerHeight
    end

    if self.fillAlongRow and backwards then
        x = border + innerWidth - fillLength
    elseif backwards then
        y = border + innerHeight - fillLength
    end

    self.fill:SetSize(width, height)
    self.fill:SetPos(x, y)
    -- Only over the fill: over the empty part it lightens the background grey.
    self.textureLayer:ClipTo(x, y, width, height)

    -- Shown again, the fill loses its place in the stack and can cover the
    -- texture and ticks, so they're put back over it next frame.
    local isEmpty = fillLength <= 0
    if self.fill.hidden and not isEmpty then
        self.partsMade = true
    end

    self.fill.hidden = isEmpty
end

--- Draws the current values: hiding, fill, ticks and texts.
---@private
function Bar:redraw()
    local curr, max = self.curr, self.max
    local isEmpty = curr == nil or curr <= 0
    self:setHidden(self.hideWhenEmpty and not self.movable and isEmpty)
    local fillCurr = self.fillCurr or curr
    local ratio = 0
    if fillCurr ~= nil and max ~= nil and max > 0 then
        ratio = clamp(fillCurr / max, 0, 1)
    end

    -- Inverted bars read as "full when there's nothing left", which also
    -- covers no data and a zero maximum (e.g. a never-used ability).
    if self.invertFill then
        ratio = 1 - ratio
    end

    if max ~= self.ticksMax then
        self.ticksMax = max
        self:layoutTicks(max)
    end

    local fillLength = self:fillLengthFor(ratio)
    if fillLength ~= self.fillLength then
        self.fillLength = fillLength
        self:layoutFill(fillLength)
    end

    -- A smoothed fill redraws every frame, but each text only reformats
    -- when its values change (see TextNodes:SetValues).
    local textShown = true
    self.texts:SetValues(curr, max, self.stacks, self.name, self.ammo, self.info, textShown, textTemplate.NO_DATA)
end

--- Destroys the bar and everything in it.
function Bar:Destroy()
    self:destroyOutline()
    self.root:Destroy()
    self.root = nil
    self.texts:Destroy()
end

return Bar
