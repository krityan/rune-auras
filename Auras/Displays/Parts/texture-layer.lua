-- A texture drawn over a Bar's, Orb's or segment's inside (see
-- Auras/Displays/Options/textures). A plugin's own image draws untinted, so a
-- texture is shading: white where it lightens and black where it darkens,
-- with how much as each pixel's opacity, drawn over the coloured fill. Its
-- parts are made only once a texture is picked, to save interface parts.

local gameApi = require("GameData/game-api")
local textures = require("Auras/Displays/Options/textures")

--- A rectangle in the parent.
---@class TextureBox
---@field x number
---@field y number
---@field width number
---@field height number

---@class TextureLayer
---@field parent userdata
---@field clip userdata? A layer over the part of the box that shows the texture (see ClipTo), which cuts off the rest; made with the sprite.
---@field sprite userdata? The texture over the whole box, in the clip, so it stays put as the clip changes.
---@field image userdata? The image the sprite shows.
---@field box TextureBox? The box the texture covers.
---@field shownX number? The part of it showing, as last set (see ClipTo); kept as numbers, as a smooth fill changes it every Logic tick.
---@field shownY number?
---@field shownWidth number?
---@field shownHeight number?
---@field active boolean Whether a texture is picked and its image has loaded.
local TextureLayer = {}
TextureLayer.__index = TextureLayer

local IMAGE_FOLDER = "Textures"
-- An orb's copy of a texture is cut to a circle: the texture's id with this after it.
local ORB_SUFFIX = "_orb"

-- Whether a missing texture image, or one the sprite wouldn't take, has been reported.
local warnedMissing, warnedUnassigned = false, false

local function setImage(sprite, image) sprite.sprite = image end

--- A texture layer, with nothing made until a texture is picked.
---@param parent userdata The layer the texture goes in.
---@return TextureLayer
function TextureLayer.new(parent)
    return setmetatable({ parent = parent, active = false }, TextureLayer)
end

--- The image a texture is drawn with, or nil for none, or one not loaded
--- (new images need a plugin refresh), which is reported once.
---@param textureID TextureID
---@param isRound boolean An orb's circle-cut copy.
---@return userdata?
local function textureImage(textureID, isRound)
    if textureID == textures.NONE then
        return nil
    end

    local image = gameApi.ResourceImage(IMAGE_FOLDER, textureID .. (isRound and ORB_SUFFIX or ""))
    if image == nil and not warnedMissing then
        warnedMissing = true
        log("RuneAuras: textures need the images in resources/Textures; refresh the plugin (prf) to load them.")
    end

    return image
end

--- Makes the clip and the sprite in it.
---@param self TextureLayer
local function makeParts(self)
    self.clip = ui.Layer.new(self.parent)
    self.clip.clickthrough = true
    self.sprite = ui.Sprite.new(self.clip)
    self.sprite.clickthrough = true
end

--- Draws a texture over a box, all of it showing until ClipTo narrows it, or
--- hides it for none. New parts land on top of everything in the parent,
--- and ones shown again lose their place, so the caller restacks its parts
--- next frame when this says so.
---@param textureID any The aura's texture; one that isn't listed is none.
---@param isRound boolean An orb's circle-cut copy.
---@param x number The box, in the parent.
---@param y number
---@param width number
---@param height number
---@return boolean needsRestack The parts were made or shown again.
function TextureLayer:Apply(textureID, isRound, x, y, width, height)
    local image = textureImage(textures.ID(textureID), isRound)
    self.active = image ~= nil

    if not self.active then
        if self.clip ~= nil then
            self.clip.hidden = true
        end

        return false
    end

    local needsRestack = self.clip == nil or self.clip.hidden == true

    if self.clip == nil then
        makeParts(self)
    end

    self.box = { x = x, y = y, width = width, height = height }
    self.shownX = nil
    -- Sized here too, as the part showing can start empty.
    self.sprite:SetSize(width, height)
    self:ClipTo(x, y, width, height)

    -- After sizing: an image given to a sprite still 0 by 0 draws nothing.
    if image ~= self.image then
        local assigned, problem = pcall(setImage, self.sprite, image)
        if assigned then
            self.image = image
        elseif not warnedUnassigned then
            warnedUnassigned = true
            log("RuneAuras: a texture couldn't be drawn: " .. tostring(problem))
        end
    end

    return needsRestack
end

--- Shows the texture only over part of its box, such as the fill, so it
--- doesn't shade what's around it; none of it for an empty one. The texture
--- itself stays where the box puts it, so it doesn't stretch as the part
--- grows. Does nothing without a texture.
---@param x number The part showing, in the parent.
---@param y number
---@param width number 0 or less shows none.
---@param height number
function TextureLayer:ClipTo(x, y, width, height)
    if not self.active then
        return
    end

    local isSame = self.shownX == x and self.shownY == y and self.shownWidth == width and self.shownHeight == height
    if isSame then
        return
    end

    self.shownX, self.shownY, self.shownWidth, self.shownHeight = x, y, width, height
    local isEmpty = width <= 0 or height <= 0
    self.clip.hidden = isEmpty

    if isEmpty then
        return
    end

    local box = self.box
    self.clip:SetPos(x, y)
    self.clip:SetSize(width, height)
    self.sprite:SetPos(box.x - x, box.y - y)
    self.sprite:SetSize(box.width, box.height)
end

--- Brings the texture to the front of its parent, if it's showing.
function TextureLayer:Raise()
    if self.clip ~= nil and not self.clip.hidden then
        self.clip:MoveToFront()
    end
end

return TextureLayer
