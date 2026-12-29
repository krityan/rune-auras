-- The Texture dropdown Bars, Orbs and Segmented bars share in their
-- Appearance section (see Auras/Displays/Options/textures).

local textures = require("Auras/Displays/Options/textures")
local choiceCombo = require("UI/Controls/choice-combo")

local texturePicker = {}

--- Adds the Texture dropdown, showing the aura's texture (None for one that
--- isn't listed, as it's drawn).
---@param view EditorView
---@param textureID any The aura's texture.
---@param onChange fun(textureID: TextureID) Called when a different texture is picked.
function texturePicker.Add(view, textureID, onChange)
    choiceCombo.Add(view, {
        label = "Texture",
        choices = textures.CHOICES,
        value = textures.ID(textureID),
        tooltip = "Shading over the inside",
        onChange = onChange,
    })
end

return texturePicker
