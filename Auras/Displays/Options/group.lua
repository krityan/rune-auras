-- A Group aura's options. A group is only a point its contents are placed
-- from (see auraStore.CreateGroup), so its one option is its scale, which
-- dynamic groups share.

local maths = require("Auras/Helpers/maths")

--- A group's options, of either kind.
---@class GroupOptions: Aura
---@field scale number How many times bigger its contents draw, sizes and offsets from its point alike (see Scale).

---@type DisplayOptions
local groupOptions = {}

groupOptions.defaults = {
    scale = 1,
}

-- Scale's range and the step it moves in.
groupOptions.limits = { minScale = 0.1, maxScale = 5, scaleStep = 0.1 }

local STEPS_PER_UNIT = 1 / groupOptions.limits.scaleStep

--- A group's scale as it's used: rounded to its step and kept in range, as
--- a saved or pasted one can be anything, and saving can lose a little
--- precision.
---@param value any
---@return number
function groupOptions.Scale(value)
    if type(value) ~= "number" or value ~= value then
        return groupOptions.defaults.scale
    end

    local limits = groupOptions.limits
    local stepped = math.floor(value * STEPS_PER_UNIT + 0.5) / STEPS_PER_UNIT
    return maths.Clamp(stepped, limits.minScale, limits.maxScale)
end

return groupOptions
