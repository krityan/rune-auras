-- Drawing at a group's scale (see groupOptions.Scale): a display in a
-- scaled group draws its sizes, spacing and offsets that many times bigger,
-- so the group's footprint grows or shrinks around its point. Displays
-- limit their options as the editor does first, then scale them, so a
-- scaled display can go past those limits.

local anchors = require("Auras/Helpers/anchors")

local scaling = {}

--- The scale a display draws at: its group's times the groups' around it
--- (its group point's), or 1 outside any group.
---@param display { groupPoint: GroupPoint? }
---@return number
function scaling.Of(display)
    local point = display.groupPoint
    return point ~= nil and point.scale or 1
end

--- A length or offset at a scale, to whole interface units.
---@param value number
---@param scale number
---@return integer
function scaling.Length(value, scale)
    return math.floor(value * scale + 0.5)
end

--- A size at a scale: at least 1, so nothing shrinks away.
---@param value number
---@param scale number
---@return integer
function scaling.Size(value, scale)
    return math.max(1, scaling.Length(value, scale))
end

--- A border's thickness at a scale: none stays none, and any other is at
--- least 1.
---@param value number
---@param scale number
---@return integer
function scaling.Border(value, scale)
    if value <= 0 then
        return 0
    end

    return scaling.Size(value, scale)
end

--- An offset at a scale of 1 for one drawn at a scale, rounded as offsets
--- are kept (see anchors.RoundOffset): what a drag on screen moved an aura
--- by in its group's coordinates.
---@param value number
---@param scale number
---@return number
function scaling.Unscale(value, scale)
    return anchors.RoundOffset(value / scale)
end

return scaling
