-- Group editor settings (see TypeEditor in UI/Editor/aura-editor). A group
-- is only a point its contents are placed from, so the editor drops the
-- data source, appearance, text and size sections for it, and adds Scale,
-- which dynamic groups share.

local groupOptions = require("Auras/Displays/Options/group")
local numberInput = require("UI/Controls/number-input")

---@type TypeEditor
local groupEditor = {}

groupEditor.usesSource = false
groupEditor.usesAppearance = false
groupEditor.usesText = false

-- The decimals Scale shows, matching its step.
local SCALE_DECIMALS = 1

--- The Scale section: how many times bigger everything in the group draws,
--- sizes and distances from its point alike.
---@param view EditorView
---@param aura GroupOptions
---@param update fun(key: string, value: any)
function groupEditor.scale(view, aura, update)
    local limits = groupOptions.limits
    numberInput.Add(view, {
        label = "Scale",
        value = groupOptions.Scale(aura.scale),
        min = limits.minScale,
        max = limits.maxScale,
        step = limits.scaleStep,
        decimals = SCALE_DECIMALS,
        slider = true,
        onChange = function(value) update("scale", groupOptions.Scale(value)) end,
    })
end

return groupEditor
