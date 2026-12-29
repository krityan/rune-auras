-- Segmented bar display: small bars in a row or column, one per stack or
-- charge, filled while that many are up; a recharging charge's fills as it
-- recharges, with an optional texture on each. The box fits every segment,
-- so it doesn't move as stacks change.

local Border = require("Auras/Displays/Parts/border")
local dataSources = require("Auras/Registries/data-sources")
local TextNodes = require("Auras/Displays/Parts/text-nodes")
local placement = require("Auras/Displays/Parts/placement")
local maths = require("Auras/Helpers/maths")
local growDirections = require("Auras/Helpers/grow-directions")
local rectangles = require("Auras/Displays/Parts/rectangles")
local scaling = require("Auras/Displays/Parts/scaling")
local TextureLayer = require("Auras/Displays/Parts/texture-layer")
local segmentsOptions = require("Auras/Displays/Options/segments")
local textures = require("Auras/Displays/Options/textures")

local clamp = maths.Clamp
local newRectangle = rectangles.Filled
local defaults = segmentsOptions.defaults
local limits = segmentsOptions.limits

--- One segment's components and place.
---@class SegmentPart
---@field layer userdata
---@field background userdata
---@field fill userdata
---@field frame Border? Made once it has a thickness.
---@field textureLayer TextureLayer Over the fill only (see clipTexture).
---@field row integer 0-based.
---@field slot integer 0-based place along its row.
---@field rowCount integer How many its row holds (the last may be short).
---@field border integer
---@field innerWidth number Inside the border, where the fill goes.
---@field innerHeight number
---@field horizontal boolean Fills along x (see fillPartway).
---@field backwards boolean Fills from the far end.
---@field x number Its place in the full box, kept so fitBox can shift it.
---@field y number
---@field width number
---@field height number
---@field isFilled boolean? Filled, or recharging (for fitBox).

---@class Segments: Placed
---@field parts SegmentPart[] Made as needed and reused.
---@field texts TextNodes The progress text: drawn beside the root (see Placed.overlay), over the recharging segment.
---@field scale number Its group scale as last laid out (see SegmentLayout.scale); set by Apply.
---@field textList TextNode[] The progress text's one node, or none.
---@field hasTexture boolean Its aura has a texture, so a fill shown again restacks it (see showFill).
local Segments = {}
Segments.__index = Segments
placement.Mixin(Segments)

-- The border leaves at least this much inside the smallest segment.
local MIN_INNER_SIZE = 2

--- Creates a segmented bar for an aura. If the game runs out of interface
--- parts partway (see the aura manager), the root goes, taking whatever was
--- made in it, and the error is raised again.
---@param parent userdata
---@param aura SegmentsOptions
---@param groupPoint GroupPoint?
---@return Segments
function Segments.new(parent, aura, groupPoint)
    local self = setmetatable({ parent = parent, groupPoint = groupPoint }, Segments)
    self.root = ui.Layer.new(parent)
    local ok, problem = pcall(function()
        self.parts = {}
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

--- A segment's components, made if needed. Its border is made once it has a
--- thickness (the game has 4,096 interface parts in all).
---@param index integer
---@return SegmentPart
---@private
function Segments:segmentPart(index)
    local part = self.parts[index]
    if part == nil then
        local layer = ui.Layer.new(self.root)
        layer.clickthrough = true
        part = {
            layer = layer,
            background = newRectangle(layer, 0),
            fill = newRectangle(layer, 0),
            textureLayer = TextureLayer.new(layer),
        }
        self.parts[index] = part
    end

    return part
end

--- Where a segment starts along the grow direction, and how long it is: a
--- fixed size each, or a share of the total length with the remainder
--- spread so the row is exactly that long.
---@param slot integer 0-based place along the row.
---@param slots integer Segments per row.
---@param size number Each segment's length, without a total.
---@param total number? The row's length, with sizeBy "total".
---@param spacing number
---@return number start
---@return number length
local function slotSpan(slot, slots, size, total, spacing)
    if total == nil then
        return slot * (size + spacing), size
    end

    local start = (slot * (total + spacing)) // slots
    local finish = ((slot + 1) * (total + spacing)) // slots - spacing
    return start, math.max(1, finish - start)
end


--- The layout every segment is placed from.
---@class SegmentLayout
---@field count integer
---@field perRow integer
---@field horizontal boolean
---@field centred boolean
---@field grow GrowID
---@field alongSize number Each segment's length along the grow direction.
---@field acrossSize number
---@field spacing number
---@field total number? With sizeBy "total".
---@field rowLength number
---@field border integer
---@field scale number Its group scale, which the sizes and spacing are at.

--- Works out the layout from an aura's options at its group scale (see
--- scaling.Of), and sizes the full box.
---@param aura SegmentsOptions
---@return SegmentLayout
---@private
function Segments:computeLayout(aura)
    local scale = scaling.Of(self)
    local count, perRow, unscaledSpacing = segmentsOptions.RowOptions(aura)
    local spacing = scaling.Length(unscaledSpacing, scale)
    local segmentWidth = clamp(aura.segmentWidth or defaults.segmentWidth, limits.minSize, limits.maxWidth)
    local segmentHeight = clamp(aura.segmentHeight or defaults.segmentHeight, limits.minSize, limits.maxHeight)
    segmentWidth, segmentHeight = scaling.Size(segmentWidth, scale), scaling.Size(segmentHeight, scale)
    local grow = aura.grow or defaults.grow
    local horizontal = growDirections.IsHorizontal(grow)

    -- Along the grow direction a row holds perRow; rows stack across it.
    local rows = (count + perRow - 1) // perRow
    local alongSize = horizontal and segmentWidth or segmentHeight
    local acrossSize = horizontal and segmentHeight or segmentWidth
    local total = nil
    if aura.sizeBy == "total" then
        total = clamp(math.floor(aura.totalLength or defaults.totalLength), segmentsOptions.MinimumTotal(aura),
            limits.maxTotal)
        -- Still at least a pixel a segment once scaled.
        total = math.max(scaling.Length(total, scale), perRow + (perRow - 1) * spacing)
    end

    local rowLength = total or (perRow * alongSize + (perRow - 1) * spacing)
    local acrossLength = rows * acrossSize + (rows - 1) * spacing
    -- The full box; redraw shrinks it to the filled segments in a dynamic
    -- group with empty ones hidden (see fitBox).
    self.fullWidth = horizontal and rowLength or acrossLength
    self.fullHeight = horizontal and acrossLength or rowLength
    self.width, self.height = self.fullWidth, self.fullHeight
    self.root:SetSize(self.width, self.height)

    local _, firstLength = slotSpan(0, perRow, alongSize, total, spacing)
    local smallest = math.min(acrossSize, firstLength)
    local border = scaling.Border(clamp(aura.borderThickness or defaults.borderThickness, 0, limits.maxBorder), scale)
    return {
        count = count, perRow = perRow, horizontal = horizontal, centred = growDirections.IsCentred(grow), grow = grow,
        alongSize = alongSize, acrossSize = acrossSize, spacing = spacing, total = total, rowLength = rowLength,
        border = clamp(border, 0, math.max(0, (smallest - MIN_INNER_SIZE) // 2)),
        scale = scale,
    }
end

--- Where a segment starts along the grow direction, and how long it is,
--- for its place in the layout. A short last row of a centred bar sits in
--- the middle of the full row.
---@param layout SegmentLayout
---@param slot integer
---@param rowCount integer
---@return number start
---@return number length
local function alongSpan(layout, slot, rowCount)
    local perRow, alongSize, total, spacing = layout.perRow, layout.alongSize, layout.total, layout.spacing
    if layout.centred then
        local lastStart, lastLength = slotSpan(rowCount - 1, perRow, alongSize, total, spacing)
        local offset = (layout.rowLength - (lastStart + lastLength)) // 2
        local start, length = slotSpan(slot, perRow, alongSize, total, spacing)
        return start + offset, length
    end

    if growDirections.IsBackwards(layout.grow) then
        slot = perRow - 1 - slot
    end

    return slotSpan(slot, perRow, alongSize, total, spacing)
end

--- Shows a segment's texture only over its fill, and none while the fill
--- is hidden: over the empty part it lightens the background grey.
---@param part SegmentPart
---@param x number Where the fill is, in the segment.
---@param y number
---@param width number
---@param height number
local function clipTexture(part, x, y, width, height)
    if part.fill.hidden then
        width, height = 0, 0
    end

    part.textureLayer:ClipTo(x, y, width, height)
end

--- Shows a segment's texture over its whole inside, where a full fill is.
---@param part SegmentPart
local function clipTextureWhole(part)
    clipTexture(part, part.border, part.border, part.innerWidth, part.innerHeight)
end

--- Fills part of a segment along the grow direction, from the end it grows
--- from.
---@param part SegmentPart
---@param progress number 0 to 1.
local function fillPartway(part, progress)
    local fill = part.fill
    local innerWidth, innerHeight = part.innerWidth, part.innerHeight
    local width, height = innerWidth, innerHeight
    if part.horizontal then
        width = math.floor(innerWidth * progress + 0.5)
    else
        height = math.floor(innerHeight * progress + 0.5)
    end

    local x, y = part.border, part.border
    if part.backwards and part.horizontal then
        x = x + innerWidth - width
    end

    if part.backwards and not part.horizontal then
        y = y + innerHeight - height
    end

    fill:SetPos(x, y)
    fill:SetSize(width, height)
    fill.hidden = width <= 0 or height <= 0
    clipTexture(part, x, y, width, height)
end

--- Gives a segment its whole fill back, after recharging.
---@param part SegmentPart
local function fillWhole(part)
    part.fill:SetPos(part.border, part.border)
    part.fill:SetSize(part.innerWidth, part.innerHeight)
    clipTextureWhole(part)
end

--- Places and styles one segment.
---@param index integer
---@param layout SegmentLayout
---@param aura SegmentsOptions
---@private
function Segments:layoutSegment(index, layout, aura)
    local part = self:segmentPart(index)
    local perRow, border = layout.perRow, layout.border
    local slot = (index - 1) % perRow
    local row = (index - 1) // perRow
    local rowCount = math.min(perRow, layout.count - row * perRow)
    part.row, part.slot, part.rowCount = row, slot, rowCount
    local alongStart, alongLength = alongSpan(layout, slot, rowCount)
    local acrossStart = row * (layout.acrossSize + layout.spacing)
    local x, y, width, height = alongStart, acrossStart, alongLength, layout.acrossSize
    if not layout.horizontal then
        x, y, width, height = acrossStart, alongStart, layout.acrossSize, alongLength
    end

    part.x, part.y, part.width, part.height = x, y, width, height
    part.layer:SetPos(x, y)
    part.layer:SetSize(width, height)

    if part.frame == nil and border > 0 then
        part.frame = Border.new(part.layer, 0)
    end

    if part.frame ~= nil then
        part.frame:Layout(width, height, border)
        part.frame:SetColour(aura.borderColour)
    end

    part.background:SetPos(border, border)
    part.background:SetSize(width - border * 2, height - border * 2)
    part.background.rgba = aura.backgroundColour
    part.border, part.innerWidth, part.innerHeight = border, width - border * 2, height - border * 2
    part.horizontal, part.backwards = layout.horizontal, growDirections.IsBackwards(layout.grow)
    fillWhole(part)
    part.fill.rgba = aura.colour
    part.layer.hidden = false
    local isRound = false
    if part.textureLayer:Apply(aura.texture, isRound, border, border, part.innerWidth, part.innerHeight) then
        self.partsMade = true
    end
end

--- Notes a segment's fill shown again: it loses its place in the stack and
--- can cover the segment's texture, which is put back over it next frame.
---@param part SegmentPart
---@param wasHidden boolean Whether the fill was hidden before the change.
---@private
function Segments:showFill(part, wasHidden)
    if self.hasTexture and wasHidden and not part.fill.hidden then
        self.partsMade = true
    end
end

--- The frame after a part was made or shown again (see partsMade), puts
--- each segment's texture back over its fill.
function Segments:RaiseParts()
    if not self.partsMade then
        return
    end

    self.partsMade = false

    for index = 1, self.count do
        self.parts[index].textureLayer:Raise()
    end
end

--- The progress text's node, from the aura's text options, centred on
--- the recharging segment; none unless it's wanted.
---@param aura SegmentsOptions
---@return TextNode[]
---@private
function Segments:progressTexts(aura)
    if not (self.recharges and aura.showProgressText == true) then
        return {}
    end

    return { {
        key = 1,
        showText = true,
        textTemplate = aura.textTemplate,
        textColour = aura.textColour,
        textFont = aura.textFont,
        textSize = aura.textSize,
        timeFormat = aura.timeFormat,
        decimalsBelow = aura.decimalsBelow,
        bareSeconds = aura.bareSeconds,
        fullTicks = aura.fullTicks,
        percentDecimals = aura.percentDecimals,
        anchor = "centre",
        x = 0,
        y = 0,
    } }
end

--- Lays the segments out and restyles them from the aura.
---@param aura SegmentsOptions
function Segments:Apply(aura)
    local layout = self:computeLayout(aura)
    for index = 1, layout.count do
        self:layoutSegment(index, layout, aura)
    end

    for index = layout.count + 1, #self.parts do
        self.parts[index].layer.hidden = true
    end

    self.count, self.perRow, self.centred = layout.count, layout.perRow, layout.centred
    self.scale = layout.scale
    self.showEmpty = aura.showEmpty ~= false
    self.hasTexture = textures.ID(aura.texture) ~= textures.NONE
    self.recharges = segmentsOptions.Recharges(dataSources.ForAura(aura))
    self.stacksPerSegment = segmentsOptions.StacksPerSegment(aura, self.recharges)
    self.showPartial = aura.showPartial ~= false
    self.textList = self:progressTexts(aura)
    -- Laid out on the recharging segment by the next redraw.
    self.textPart = nil
    self:place(aura)
    self:setMovable(aura.unlocked)
    -- Redrawn for the new layout.
    self.filled = nil
    self:redraw()
end

--- Shows how many segments are filled: the source's stacks (for a buff) or
--- charges (for an ability), otherwise its current value, whole, each
--- segment standing for stacksPerSegment of them (with showPartial, any
--- left over fill the next one partway). For a cooldown, the next
--- charge's segment fills by how far it has recharged.
---@param curr number?
---@param max number?
---@param fillCurr number? The unrounded time left, for a smooth fill.
---@param stacks number?
function Segments:SetValue(curr, max, fillCurr, stacks)
    local stackCount = stacks
    if stackCount == nil and curr ~= nil then
        stackCount = math.floor(curr)
    end

    stackCount = math.max(0, stackCount or 0)
    local filled, progress = segmentsOptions.FilledSegments(stackCount, self.stacksPerSegment, self.showPartial)
    local isRecharging = self.recharges and curr ~= nil and curr > 0 and max ~= nil and max > 0
    if isRecharging then
        progress = clamp(1 - (fillCurr or curr) / max, 0, 1)
    end

    self.curr, self.max, self.stacks = curr, max, stacks
    self.value, self.progress = filled, progress
    -- It returns early unless something it draws changed: the value, or
    -- what the aura manager sets after it's made (layoutManaged, forceShown).
    self:redraw()
    self:drawText()
end

--- The source's name, for $name, $ammo, $target and $keybind in the progress text.
--- The icon is unused: segments show none.
---@param name string?
---@param _spriteID integer|userdata?
---@param _objectID integer?
---@param ammo string?
---@param info TextInfo?
function Segments:SetDetails(name, _spriteID, _objectID, ammo, info)
    self.name, self.ammo, self.info = name, ammo, info
end

--- Fills the progress text while a charge is recharging; it only reformats
--- when its values change (see TextNodes:SetValues).
---@private
function Segments:drawText()
    local isShown = self.progress ~= nil
    self.texts:SetValues(self.curr, self.max, self.stacks, self.name, self.ammo, self.info, isShown, "")
end

--- Sizes the box to the filled segments or to all of them, moving the
--- segments so the box starts at 0, 0: with backwards or centred growth the
--- filled ones don't start at the box's corner.
---@param toFilled boolean Fit to the filled ones (when some but not all are).
---@private
function Segments:fitBox(toFilled)
    local minX, minY, maxX, maxY = 0, 0, self.fullWidth, self.fullHeight
    local someFilled = self.filled > 0 and self.filled < self.count
    if toFilled and someFilled then
        minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge

        for index = 1, self.count do
            local part = self.parts[index]
            if part.isFilled then
                minX, minY = math.min(minX, part.x), math.min(minY, part.y)
                maxX, maxY = math.max(maxX, part.x + part.width), math.max(maxY, part.y + part.height)
            end
        end
    end

    for index = 1, self.count do
        local part = self.parts[index]
        part.layer:SetPos(part.x - minX, part.y - minY)
    end

    local width, height = maxX - minX, maxY - minY
    if width ~= self.width or height ~= self.height then
        self.width, self.height = width, height
        self.root:SetSize(width, height)
        self:syncOverlay()
    end
end

--- Whether a segment is filled. Rows fill in order; centred, the filled
--- ones in the row being filled are its middle segments.
---@param index integer
---@param part SegmentPart
---@param filled integer
---@return boolean
---@private
function Segments:isSegmentFilled(index, part, filled)
    if not self.centred then
        return index <= filled
    end

    local filledInRow = math.max(0, math.min(part.rowCount, filled - part.row * self.perRow))
    local firstFilled = (part.rowCount - filledInRow) // 2
    return part.slot >= firstFilled and part.slot < firstFilled + filledInRow
end

--- The segment the next charge fills: the one filling one more would add.
---@param filled integer
---@return integer? index nil when every segment is filled.
---@private
function Segments:nextSegment(filled)
    if filled >= self.count then
        return nil
    end

    for index = 1, self.count do
        local part = self.parts[index]
        if self:isSegmentFilled(index, part, filled + 1) and not self:isSegmentFilled(index, part, filled) then
            return index
        end
    end

    return nil
end

--- Lays the progress text out on the recharging segment, when that changed
--- (its size can differ by segment, and fitBox moves them).
---@param part SegmentPart?
---@private
function Segments:placeText(part)
    if part == nil then
        return
    end

    if part ~= self.textPart then
        self.textPart = part
        -- Only a timed source recharges, which the progress text needs.
        local timed = self.recharges
        self.texts:Apply(self.textList, part.width, part.height, timed, self.scale)
    end

    self.overlayX, self.overlayY = part.layer.x, part.layer.y
    self:syncOverlay()
end

--- Shows the filled segments, the recharging one, and the empty ones
--- unless hidden.
---@private
function Segments:redraw()
    local filled = math.min(self.value or 0, self.count)
    local isManaged = self.layoutManaged == true
    -- Unlocked, or in an unlocked dynamic group, every segment shows, so the
    -- whole display can be found.
    local showEmpty = self.showEmpty or self.movable or self.forceShown == true
    local progress = self.progress
    local isLaidOutAsDrawn = isManaged == self.drawnManaged and showEmpty == self.drawnShowEmpty
    if filled == self.filled and progress == self.drawnProgress and isLaidOutAsDrawn then
        return
    end

    -- Most steps while recharging only move the recharging segment's fill.
    local onlyRecharged = filled == self.filled and isLaidOutAsDrawn and progress ~= nil and self.drawnProgress ~= nil
    self.drawnProgress = progress

    if onlyRecharged then
        -- None when every segment is already filled (fewer than the charges).
        local part = self.partwayIndex ~= nil and self.parts[self.partwayIndex] or nil
        if part ~= nil then
            local wasHidden = part.fill.hidden
            fillPartway(part, progress)
            self:showFill(part, wasHidden)
        end

        return
    end

    self.filled, self.drawnManaged, self.drawnShowEmpty = filled, isManaged, showEmpty
    local rechargingIndex = progress and self:nextSegment(filled) or nil
    if self.partwayIndex ~= nil and self.partwayIndex ~= rechargingIndex then
        fillWhole(self.parts[self.partwayIndex])
    end

    self.partwayIndex = rechargingIndex

    for index = 1, self.count do
        local part = self.parts[index]
        local isFilled = self:isSegmentFilled(index, part, filled)
        local isRecharging = index == rechargingIndex
        part.isFilled = isFilled or isRecharging
        local wasHidden = part.fill.hidden
        part.fill.hidden = not isFilled
        part.layer.hidden = not (isFilled or isRecharging or showEmpty)

        if isRecharging then
            fillPartway(part, progress)
        else
            clipTextureWhole(part)
        end

        self:showFill(part, wasHidden)
    end

    -- In a dynamic group with empty segments hidden, only the filled ones
    -- take up room, so the group packs it to them. Anywhere else the box
    -- stays full size, so an anchored bar doesn't move as stacks change.
    self:fitBox(isManaged and not showEmpty)
    self:placeText(rechargingIndex and self.parts[rechargingIndex])
    -- With nothing to draw it hides itself (as Bar's Hide when empty does),
    -- so a dynamic group closes up around it and a condition's Hide can
    -- still override it.
    self:setHidden(filled == 0 and rechargingIndex == nil and not showEmpty)
end

--- Destroys the display and everything in it.
function Segments:Destroy()
    self:destroyOutline()
    self.root:Destroy()
    self.root = nil
    self.texts:Destroy()
end

return Segments
