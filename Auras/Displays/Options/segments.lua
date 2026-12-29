-- A Segmented bar aura's options: defaults, limits, choices and the rules the
-- display and editor share (how many to a row, the shortest total length).
-- Kept apart from the drawing code so reading them doesn't load it.

local maths = require("Auras/Helpers/maths")
local textures = require("Auras/Displays/Options/textures")

local clamp = maths.Clamp

--- A segmented bar aura's options.
---@class SegmentsOptions: Aura
---@field segments integer How many: sources don't say how many stacks a buff can have.
---@field stacksPerSegment integer How many stacks (or how much of the value) each segment stands for; not for a source that recharges, whose segments are charges.
---@field showPartial boolean With stacksPerSegment above 1, fill the next segment partway with the stacks left over; false shows only whole segments.
---@field perRow integer Segments per row before wrapping; 0: never.
---@field grow GrowID From the box's matching edge, or from the middle outwards both ways (centred).
---@field segmentWidth number With sizeBy "segment".
---@field segmentHeight number
---@field sizeBy "segment"|"total" Size each segment, or fit a row into totalLength along the grow direction (so a condition changing the count keeps the length).
---@field totalLength number
---@field spacing number
---@field showEmpty boolean false hides the unfilled ones (all show while unlocked).
---@field showProgressText boolean For a cooldown, show the aura's text template on the recharging segment.
---@field backgroundColour integer
---@field borderColour integer
---@field borderThickness integer
---@field texture TextureID Shading drawn over each segment's inside (see Auras/Displays/Options/textures).

---@class SegmentsDisplayOptions: DisplayOptions
local segmentsOptions = {}

-- The display sizes itself, so its aura's width/height are only nominal and
-- the editor reads its size from the aura manager (see auraManager.ScreenSize).
segmentsOptions.sizesItself = true

segmentsOptions.defaults = {
    segments = 12,
    stacksPerSegment = 1,
    showPartial = true,
    perRow = 0,
    grow = "right",
    segmentWidth = 30,
    segmentHeight = 12,
    sizeBy = "segment",
    totalLength = 300,
    spacing = 2,
    showEmpty = true,
    showProgressText = false,
    colour = 0x2ECC40FF,
    backgroundColour = 0x000000B4,
    borderColour = 0x000000FF,
    borderThickness = 1,
    texture = textures.NONE,
    width = 100,
    height = 12,
}

segmentsOptions.SIZE_BY = {
    { id = "segment", label = "Each segment" },
    { id = "total", label = "Total length" },
}

segmentsOptions.limits = {
    maxSegments = 30,
    maxStacksPerSegment = 50,
    minSize = 4, maxWidth = 300, maxHeight = 100,
    maxTotal = 1200,
    maxSpacing = 20,
    maxBorder = 4,
}

--- An aura's segment count, how many go in a row and the spacing, within
--- the limits. perRow 0 (or more than the count) puts them all in one row.
---@param aura SegmentsOptions
---@return integer count
---@return integer perRow
---@return number spacing
function segmentsOptions.RowOptions(aura)
    local limits, defaults = segmentsOptions.limits, segmentsOptions.defaults
    local count = clamp(math.floor(aura.segments or defaults.segments), 1, limits.maxSegments)
    local perRow = math.floor(aura.perRow or 0)
    if perRow <= 0 or perRow > count then
        perRow = count
    end

    local spacing = clamp(aura.spacing or defaults.spacing, 0, limits.maxSpacing)
    return count, perRow, spacing
end

--- The shortest a row can be with an aura's count, per row and spacing: a
--- pixel per segment plus the spacing. The display clamps totalLength to
--- it, and the editor's total length control starts there.
---@param aura SegmentsOptions
---@return integer
function segmentsOptions.MinimumTotal(aura)
    local _, perRow, spacing = segmentsOptions.RowOptions(aura)
    return math.min(segmentsOptions.limits.maxTotal, perRow + (perRow - 1) * spacing)
end

--- How many stacks each of an aura's segments stands for, within the
--- limits: always 1 for a source that recharges (see Recharges).
---@param aura SegmentsOptions
---@param recharges boolean
---@return integer
function segmentsOptions.StacksPerSegment(aura, recharges)
    if recharges then
        return 1
    end

    local stacks = math.floor(aura.stacksPerSegment or segmentsOptions.defaults.stacksPerSegment)
    return clamp(stacks, 1, segmentsOptions.limits.maxStacksPerSegment)
end

--- How many segments a number of stacks fills: whole ones, and with
--- showPartial, how far the next one is filled by the stacks left over,
--- so every stack shows (3 at 2 a segment fill one and half the next).
---@param stacks number Whole; anything after the point is dropped.
---@param stacksPerSegment integer
---@param showPartial boolean
---@return integer filled
---@return number? partway 0 to 1 of the next segment; nil with none left over, or without showPartial.
function segmentsOptions.FilledSegments(stacks, stacksPerSegment, showPartial)
    local whole = math.floor(stacks)
    local filled = whole // stacksPerSegment
    local leftOver = whole - filled * stacksPerSegment
    if leftOver <= 0 or not showPartial then
        return filled, nil
    end

    return filled, leftOver / stacksPerSegment
end

--- Whether a source's segments recharge: a cooldown's charges fill them,
--- and its time the next one.
---@param source DataSource?
---@return boolean
function segmentsOptions.Recharges(source)
    return source ~= nil and source.state == "cooldown" and source.timed == true
end

return segmentsOptions
