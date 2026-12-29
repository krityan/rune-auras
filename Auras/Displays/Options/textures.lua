-- The textures Bars, Orbs and Segmented bars can draw over their inside: shading images in
-- resources/Textures (see Auras/Displays/Parts/texture-layer), listed for the
-- editor and checked when drawn.

local textures = {}

---@alias TextureID
---| "none"     # no texture: the plain fill
---| "gradient" # lighter at the top, darker at the bottom
---| "gloss"    # a bright highlight across the top
---| "bevel"    # a light upper edge and a dark lower edge
---| "glass"    # a softer highlight near the top, and on an orb a glow at the bottom, like a lens

textures.NONE = "none"

---@type Choice[] Every texture, in the editor's order.
textures.CHOICES = {
    { id = textures.NONE, label = "None" },
    { id = "gradient", label = "Gradient" },
    { id = "gloss", label = "Gloss" },
    { id = "bevel", label = "Bevel" },
    { id = "glass", label = "Glass" },
}

local TEXTURE_IDS = {}
for _, choice in ipairs(textures.CHOICES) do
    TEXTURE_IDS[choice.id] = true
end

--- A saved or pasted texture as it's drawn: none for one that isn't listed.
---@param textureID any
---@return TextureID
function textures.ID(textureID)
    if TEXTURE_IDS[textureID] then
        return textureID
    end

    return textures.NONE
end

return textures
