-- A Dynamic group aura's options: their defaults, limits and choices, for
-- the display, the store and the editor. Kept apart from the drawing code
-- (Auras/Displays/dynamic-group) so reading them doesn't load it.

local groupOptions = require("Auras/Displays/Options/group")

--- A dynamic group's options.
---@class DynamicGroupOptions: GroupOptions
---@field grow GrowID Which way they grow; or centred on the point.
---@field spacing number Pixels apart, at a scale of 1.
---@field align "start"|"centre"|"end" How they line up across the grow direction (start: top or left).

---@type DisplayOptions
local dynamicGroupOptions = {}

dynamicGroupOptions.defaults = {
    grow = "right",
    spacing = 4,
    align = "centre",
    scale = groupOptions.defaults.scale,
}

dynamicGroupOptions.ALIGN = {
    { id = "start", label = "Start (top or left)" },
    { id = "centre", label = "Centre" },
    { id = "end", label = "End (bottom or right)" },
}

dynamicGroupOptions.limits = { maxSpacing = 100 }

return dynamicGroupOptions
