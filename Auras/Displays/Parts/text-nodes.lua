-- Text nodes: drawing the value texts a Bar or Icon shows (the TextNode record
-- belongs to Auras/Store/aura-texts). They're in a layer beside the display's
-- root, not in it, as a layer clips what's in it (see Placed.overlay).

local anchors = require("Auras/Helpers/anchors")
local fading = require("Auras/Displays/Parts/fading")
local fontCatalogue = require("GameData/Catalogues/font-catalogue")
local scaling = require("Auras/Displays/Parts/scaling")
local textTemplate = require("Auras/Helpers/text-template")

--- A shown node's drawing state, and the style its text is written in.
---@class DrawnTextNode : TextStyle
---@field component userdata
---@field hideWhenReady boolean Blank while the display is ready (see SetValues).
---@field curr any The values it last formatted, so it only reformats when they change.
---@field max any
---@field stacks any
---@field name any
---@field ammo any
---@field info any
---@field shown boolean?
---@field content string?

---@class TextNodes
---@field parent userdata The layer the display is drawn in.
---@field layer userdata? Holds the texts, SPREAD bigger than the box on every side. Made with the first text.
---@field layerMade boolean? Set when the layer is made, so placement asks for the display to be restacked (see syncOverlay).
---@field x number The box's left in the parent.
---@field y number
---@field width number The box's size.
---@field height number
---@field hidden boolean
---@field fade FadeState? What fading did to the texts; made with the first fade.
---@field nodes DrawnTextNode[] The shown nodes, in order.
---@field components userdata[] Made as needed and kept, so Apply (every edit and condition change) only restyles them.
local TextNodes = {}
TextNodes.__index = TextNodes

-- How far past the box a text may run before it's cut short: a text is laid
-- out in a component this much bigger than the box on the sides it grows
-- towards (a left-anchored one grows right, a centred one both ways), in a
-- layer this much bigger on every side.
local SPREAD = 400
-- Anchor fractions at the near and far edges.
local NEAR_EDGE, FAR_EDGE = 0, 1

--- The client's alignment for an anchor's fraction along an axis.
---@param fraction number
---@return integer alignMode
local function alignFor(fraction)
    if fraction == NEAR_EDGE then
        return ui.AlignMode.TOPLEFT
    end

    if fraction == FAR_EDGE then
        return ui.AlignMode.BOTTOMRIGHT
    end

    return ui.AlignMode.CENTRE
end

--- Where a text's component starts and how long it is along one axis.
---@param fraction number The anchor's fraction along it.
---@param size number The box's size along it.
---@return number start
---@return number length
local function span(fraction, size)
    if fraction == NEAR_EDGE then
        return 0, size + SPREAD
    end

    if fraction == FAR_EDGE then
        return -SPREAD, size + SPREAD
    end

    return -SPREAD, size + SPREAD * 2
end

--- Creates the texts' holder; the layer and components are made when
--- first needed.
---@param parent userdata The layer the display is drawn in.
---@return TextNodes
function TextNodes.new(parent)
    return setmetatable({
        parent = parent, x = 0, y = 0, width = 0, height = 0, hidden = false, nodes = {}, components = {},
    }, TextNodes)
end

--- Places and sizes the layer around the box.
---@private
function TextNodes:layoutLayer()
    self.layer:SetPos(self.x - SPREAD, self.y - SPREAD)
    self.layer:SetSize(self.width + SPREAD * 2, self.height + SPREAD * 2)
end

--- The layer the texts are drawn in, made the first time.
---@return userdata
---@private
function TextNodes:ensureLayer()
    if self.layer ~= nil then
        return self.layer
    end

    self.layer = ui.Layer.new(self.parent)
    self.layer.clickthrough = true
    self.layer.hidden = self.hidden
    self:layoutLayer()
    self.layerMade = true
    return self.layer
end

--- The text component for a shown node's place, made if needed, and shown.
---@param index integer
---@return userdata
---@private
function TextNodes:component(index)
    local component = self.components[index]
    if component == nil then
        component = ui.Text.new(self:ensureLayer())
        component.isShadowed = true
        component.maxLines = 1
        component.clickthrough = true
        self.components[index] = component
    end

    component.hidden = false
    return component
end

--- Styles a component for each shown text, in order (so later ones draw on
--- top), and places them on the box. Spare components are hidden. Call in
--- the display's Apply.
---@param texts TextNode[]?
---@param width number The display's box.
---@param height number
---@param timed boolean Whether the source's values are times, which the texts' time formats write.
---@param scale number The display's group scale (see scaling.Of): offsets and sizes draw that many times bigger, the font at the nearest size it has.
function TextNodes:Apply(texts, width, height, timed, scale)
    self.width, self.height = width, height

    if self.layer ~= nil then
        self:layoutLayer()
    end

    self.nodes = {}

    for _, text in ipairs(texts or {}) do
        if text.showText ~= false then
            local component = self:component(#self.nodes + 1)
            local anchor = anchors.Get(text.anchor)
            component.alignHorizontal = alignFor(anchor.h)
            component.alignVertical = alignFor(anchor.v)
            local left, componentWidth = span(anchor.h, width)
            local top, componentHeight = span(anchor.v, height)
            -- Offsets count right and up from the anchor.
            local dx, dy = anchors.ScreenDelta(text.x or 0, text.y or 0)
            dx, dy = scaling.Length(dx, scale), scaling.Length(dy, scale)
            component:SetPos(SPREAD + left + dx, SPREAD + top + dy)
            component:SetSize(componentWidth, componentHeight)
            local size = scaling.Size(text.textSize or fontCatalogue.DEFAULT_SIZE, scale)
            -- Font first: assigning a font resets the text colour.
            component.font = fontCatalogue.Resolve(text.textFont, size)
            component.rgba = text.textColour
            -- Its content is written again on the next SetValues.
            component.content = ""
            self.nodes[#self.nodes + 1] = {
                component = component,
                template = text.textTemplate,
                timeFormat = timed and text.timeFormat or nil,
                decimalsBelow = text.decimalsBelow,
                bareSeconds = text.bareSeconds == true,
                fullTicks = text.fullTicks ~= false,
                percentDecimals = text.percentDecimals,
                hideWhenReady = text.hideWhenReady == true,
            }
        end
    end

    for index = #self.nodes + 1, #self.components do
        self.components[index].hidden = true
    end
end

--- Moves the texts with the display: x, y is its box's top-left in the parent.
---@param x number
---@param y number
function TextNodes:MoveTo(x, y)
    if x == self.x and y == self.y then
        return
    end

    self.x, self.y = x, y

    if self.layer ~= nil then
        self:layoutLayer()
    end
end

--- Hides or shows the texts with the display.
---@param hidden boolean
function TextNodes:SetHidden(hidden)
    self.hidden = hidden

    if self.layer ~= nil then
        self.layer.hidden = hidden
    end
end

--- Fades the texts with the display (see fading).
---@param alpha number 0 (invisible) to 1.
function TextNodes:SetAlpha(alpha)
    self.fade = self.fade or fading.NewState()
    fading.Apply(self.layer, self.fade, alpha)
end

--- Brings the texts in front of everything in the parent so far: called
--- right after the display's root, so they're over it.
function TextNodes:MoveToFront()
    if self.layer ~= nil then
        self.layer:MoveToFront()
    end
end

--- Destroys the texts.
function TextNodes:Destroy()
    if self.layer ~= nil then
        self.layer:Destroy()
    end

    self.layer, self.components, self.nodes = nil, {}, {}
end

--- The text a node shows for these values.
---@param node DrawnTextNode
---@return string
local function contentFor(node, curr, max, stacks, name, ammo, info, shown, noData)
    if not shown then
        return ""
    end

    if curr == nil or max == nil then
        return noData or ""
    end

    return textTemplate.Format(node, curr, max, stacks, name, ammo, info)
end

--- Fills every node from the source's values. Each only reformats when its
--- inputs change.
---@param curr number?
---@param max number?
---@param stacks number?
---@param name string?
---@param ammo string? For $ammo.
---@param info TextInfo? For the target's fields and an ability's keybind.
---@param allShown boolean false blanks them all (a Segmented bar's text while nothing recharges).
---@param noData string? What shows with no value.
---@param ready boolean? A ready cooldown or inactive buff (an Icon's), which blanks the nodes set to hide then.
function TextNodes:SetValues(curr, max, stacks, name, ammo, info, allShown, noData, ready)
    for _, node in ipairs(self.nodes) do
        local shown = allShown and not (ready and node.hideWhenReady)
        local inputsChanged = curr ~= node.curr or max ~= node.max or stacks ~= node.stacks or name ~= node.name
            or ammo ~= node.ammo or info ~= node.info or shown ~= node.shown or node.content == nil
        if inputsChanged then
            node.curr, node.max, node.stacks, node.name, node.shown = curr, max, stacks, name, shown
            node.ammo, node.info = ammo, info
            local content = contentFor(node, curr, max, stacks, name, ammo, info, shown, noData)
            if content ~= node.content then
                node.content = content
                node.component.content = content
            end
        end
    end
end

return TextNodes
