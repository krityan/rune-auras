-- Text display: only the aura's text template, filled with its data
-- source's values, so it can show a buff's time, a resource, a cast's
-- progress or a channel's name. The box sizes itself to the text.

local dataSources = require("Auras/Registries/data-sources")
local placement = require("Auras/Displays/Parts/placement")
local scaling = require("Auras/Displays/Parts/scaling")
local SourceIcon = require("Auras/Displays/Parts/source-icon")
local fontCatalogue = require("GameData/Catalogues/font-catalogue")
local textTemplate = require("Auras/Helpers/text-template")
local maths = require("Auras/Helpers/maths")
local textOptions = require("Auras/Displays/Options/text")

local clamp = maths.Clamp

---@class TextDisplay: Placed
---@field text userdata
---@field icon SourceIcon? Made when first shown.
---@field aura TextOptions Kept to place the box again from its anchor when it resizes.
---@field style TextStyle How its text is written, from its aura.
local Text = {}
Text.__index = Text
placement.Mixin(Text)

-- Space around the text inside its box.
local PAD_X, PAD_Y = 4, 2
-- The box's width is rounded up to this, so a ticking timer (whose digits
-- vary in width) doesn't resize and re-place it on every change.
local WIDTH_STEP = 4
local ALIGN = {
    left = ui.AlignMode.TOPLEFT,
    centre = ui.AlignMode.CENTRE,
    right = ui.AlignMode.BOTTOMRIGHT,
}
-- As many lines as the wrapped text needs.
local UNLIMITED_LINES = 0

--- Creates a text display for an aura. The source icon is made when first
--- shown (Apply): the game has 4,096 interface parts for everything we
--- draw. If the game runs out of them partway (see the aura manager), the
--- root goes, taking whatever was made in it, and the error is raised again.
---@param parent userdata
---@param aura TextOptions
---@param groupPoint GroupPoint?
---@return TextDisplay
function Text.new(parent, aura, groupPoint)
    local self = setmetatable({ parent = parent, groupPoint = groupPoint }, Text)

    self.root = ui.Layer.new(parent)
    local ok, problem = pcall(function()
        self.text = ui.Text.new(self.root)
        self.text.alignVertical = ui.AlignMode.CENTRE
        self.text.maxLines = UNLIMITED_LINES
        self.text.clickthrough = true

        self:bindDrag()
        self:Apply(aura)
    end)
    if not ok then
        self:destroyOutline()
        self.root:Destroy()
        error(problem, 0)
    end

    return self
end

--- Restyles the text from its aura, then formats and measures it again. In
--- a scaled group (see scaling.Of) its width limit and font size scale, the
--- font drawn at the nearest size it has.
---@param aura TextOptions
function Text:Apply(aura)
    self.aura = aura
    local limits = textOptions.limits
    local scale = scaling.Of(self)
    local maxWidth = clamp(aura.maxWidth or textOptions.defaults.maxWidth, limits.minWidth, limits.maxWidth)
    self.maxWidth = scaling.Size(maxWidth, scale)
    local textSize = scaling.Size(aura.textSize or fontCatalogue.DEFAULT_SIZE, scale)
    -- A line's height: the box's least height, and the icon's size.
    self.lineHeight = fontCatalogue.LineHeight(textSize)
    self.showIcon = aura.showIcon == true
    self.iconRight = aura.iconSide == "right"
    self.iconSize = self.showIcon and self.lineHeight or 0

    if self.showIcon and self.icon == nil then
        self.icon = SourceIcon.new(self.root)
    end

    if self.icon ~= nil then
        self.icon:SetHidden(not self.showIcon)
    end

    local iconOnLeft = self.showIcon and not self.iconRight
    self.text:SetPos(iconOnLeft and self.iconSize or 0, 0)

    -- Font first: assigning a font resets the text colour to the default.
    self.font = fontCatalogue.Resolve(aura.textFont, textSize)
    self.text.font = self.font
    self.text.rgba = aura.textColour
    self.text.isShadowed = aura.textShadow ~= false
    self.text.alignHorizontal = ALIGN[aura.textAlign] or ALIGN.centre
    local source = dataSources.ForAura(aura)
    local timed = source ~= nil and source.timed == true
    self.style = {
        template = aura.textTemplate,
        timeFormat = timed and aura.timeFormat or nil,
        decimalsBelow = aura.decimalsBelow,
        bareSeconds = aura.bareSeconds == true,
        fullTicks = aura.fullTicks ~= false,
        percentDecimals = aura.percentDecimals,
    }
    self.hideWhenEmpty = aura.hideWhenEmpty == true

    self:setMovable(aura.unlocked)
    self.textContent, self.width, self.height = nil, nil, nil
    self:redraw()
end

--- Sizes the box to the text: as wide as its widest line plus padding (and
--- the icon), wrapping at maxWidth, and as tall as its lines. Places it
--- again from its anchor, so a right-anchored text grows leftwards.
---@param content string
---@private
function Text:fit(content)
    local iconSize = self.iconSize
    local wrapWidth = math.max(1, self.maxWidth - iconSize - PAD_X * 2)
    local textWidth, textHeight = fontCatalogue.Measure(self.font, content, wrapWidth)
    if textWidth == nil then
        textWidth, textHeight = wrapWidth, self.lineHeight
    end

    local steppedWidth = math.ceil(textWidth / WIDTH_STEP) * WIDTH_STEP
    local boxWidth = math.min(steppedWidth, wrapWidth) + PAD_X * 2
    local height = math.max(textHeight + PAD_Y * 2, self.lineHeight)
    local width = boxWidth + iconSize
    if width == self.width and height == self.height then
        return
    end

    self.width, self.height = width, height
    self.root:SetSize(width, height)

    if self.showIcon then
        self.icon:Layout(self.iconRight and boxWidth or 0, (height - iconSize) // 2, iconSize)
    end

    self.text:SetSize(boxWidth, height)
    self:place(self.aura)
end

--- The source's name and icon, for $name and the icon. Called every frame;
--- "Any channel" changes them with the channel.
---@param name string?
---@param spriteID integer|userdata? A sprite id or one of our images.
---@param objectID integer?
---@param ammo string? For $ammo.
---@param info TextInfo? For the target's fields and an ability's keybind.
function Text:SetDetails(name, spriteID, objectID, ammo, info)
    if self.icon ~= nil then
        self.icon:Set(spriteID, objectID)
    end

    if name ~= self.name or ammo ~= self.ammo or info ~= self.info then
        self.name, self.ammo, self.info = name, ammo, info
        self:redraw()
    end
end

--- Shows the source's values. The smoothed value isn't used: text shows the
--- rounded value.
---@param curr number?
---@param max number?
---@param stacks number?
function Text:SetValue(curr, max, _, stacks)
    if curr == self.curr and max == self.max and stacks == self.stacks then
        return
    end

    self.curr, self.max, self.stacks = curr, max, stacks
    self:redraw()
end

--- Formats the text, hiding it when empty, and refits the box when it changed.
---@private
function Text:redraw()
    local curr, max = self.curr, self.max
    local isEmpty = curr == nil or curr <= 0
    self:setHidden(self.hideWhenEmpty and not self.movable and isEmpty)
    local content = textTemplate.NO_DATA
    if curr ~= nil and max ~= nil then
        content = textTemplate.Format(self.style, curr, max, self.stacks, self.name, self.ammo, self.info)
    end

    if content ~= self.textContent then
        self.textContent = content
        self.text.content = content
        self:fit(content)
    end
end

--- Destroys the display and everything in it.
function Text:Destroy()
    self:destroyOutline()
    self.root:Destroy()
    self.root = nil
end

return Text
