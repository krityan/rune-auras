-- Group display: a point its contents are placed from (see
-- auraStore.ScreenPoint), so the group moves as one, and a box around them
-- while it's unlocked, for dragging. The aura manager makes them in `root`.

local Border = require("Auras/Displays/Parts/border")
local anchors = require("Auras/Helpers/anchors")
local dragFollow = require("Auras/Displays/Parts/drag-follow")
local gameText = require("Auras/Helpers/game-text")
local gameApi = require("GameData/game-api")
local groupOptions = require("Auras/Displays/Options/group")
local placement = require("Auras/Displays/Parts/placement")
local scaling = require("Auras/Displays/Parts/scaling")

--- A box in the group's coordinates (the screen's).
---@class Bounds
---@field left number
---@field top number
---@field right number
---@field bottom number

--- Where a group's contents are placed from, and how big they draw.
---@class GroupPoint
---@field x number On screen.
---@field y number
---@field scale number Its group's scale times those of the groups around it (see scaling.Of).

--- A group's display. Its layer is the size of the game area and stays at
--- 0, 0, so it shares the screen's coordinates; a group has no size.
--- Dragging the box moves the layer; on release the new point is
--- reported, and the next Apply puts the layer back.
---@class Group: Display
---@field parent userdata
---@field groupPoint GroupPoint? Its parent group's point; nil at the top level.
---@field point GroupPoint Its point, handed to its contents.
---@field handle userdata The box shown while unlocked; the only part that catches clicks.
---@field backdrop userdata
---@field frame Border
---@field label userdata The group's name, on the box.
---@field bounds Bounds? Its contents' box; nil for an empty group.
---@field movable boolean
---@field grab { x: number, y: number }?
---@field onMoved fun(movedX: number, movedY: number)?
local Group = {}
Group.__index = Group

local HANDLE_RGBA = 0x6B542050
local HANDLE_BORDER_RGBA = placement.UNLOCKED_RGBA
local LABEL_RGBA = placement.UNLOCKED_RGBA
local BORDER = 2
local LABEL_HEIGHT = 20
-- The label's gap below the border.
local LABEL_GAP = 2
-- Space around the contents, and the smallest box (an empty group's box).
local HANDLE_MARGIN = 6
local MIN_HANDLE_WIDTH, MIN_HANDLE_HEIGHT = 140, 28
-- A point has no size: passed to anchors as the width and height.
local NO_SIZE = 0

--- Creates a group's display. If the game runs out of interface parts
--- partway (see the aura manager), the root goes, taking whatever was made
--- in it, and the error is raised again.
---@param parent userdata
---@param aura Aura
---@param groupPoint GroupPoint?
---@param class table? The metatable, so a display built on this one (the dynamic group) can share it.
---@return Group
function Group.new(parent, aura, groupPoint, class)
    local self = setmetatable({ parent = parent, groupPoint = groupPoint }, class or Group)

    self.root = ui.Layer.new(parent)
    local ok, problem = pcall(function()
        -- The layer covers the whole parent, so it must never catch clicks
        -- itself; only the handle does, while unlocked.
        self.root.enabled = true
        self.root.clickthrough = true

        self.handle = ui.Layer.new(self.root)
        self.backdrop = ui.Rectangle.new(self.handle)
        self.backdrop.fill = true
        self.backdrop.rgba = HANDLE_RGBA
        self.backdrop.clickthrough = true
        self.backdrop:SetPos(0, 0)
        self.frame = Border.new(self.handle, HANDLE_BORDER_RGBA)
        self.label = ui.Text.new(self.handle)
        self.label.font = gameApi.Font("MUSEO_SANS_11PT_REGULAR")
        self.label.rgba = LABEL_RGBA
        self.label.isShadowed = true
        self.label.alignHorizontal = ui.AlignMode.CENTRE
        self.label.alignVertical = ui.AlignMode.TOPLEFT
        self.label.maxLines = 1
        self.label.clickthrough = true

        self:bindDrag()
        self:Apply(aura)
    end)
    if not ok then
        self.root:Destroy()
        error(problem, 0)
    end

    return self
end

--- Lets the box be dragged by its handle, moving the layer. It follows the
--- cursor (see drag-follow); without a mouse, ONHOLD moves it, and since the
--- handle moves with the layer, only the offset from the grab point matters.
---@private
function Group:bindDrag()
    local handle = self.handle
    local root = self.root

    --- Moves the layer, to whole interface units.
    ---@param left number
    ---@param top number
    local function moveLayer(left, top)
        root:SetPos(math.floor(left), math.floor(top))
    end

    local function stopDrag()
        if self.grab == nil then
            return true
        end

        self.grab = nil
        dragFollow.Cancel(handle)

        if self.onMoved ~= nil then
            self.onMoved(root.x, root.y)
        end

        return false
    end

    handle:Subscribe(ui.Hook.ONCLICK, function(_, x, y)
        if not self.movable then
            return true
        end

        self.grab = { x = x, y = y }
        dragFollow.Start(root, handle, x, moveLayer, stopDrag)
        return false
    end)

    handle:Subscribe(ui.Hook.ONHOLD, function(_, x, y)
        if self.grab == nil then
            return true
        end

        if not dragFollow.IsFollowing(handle) then
            moveLayer(root.x + x - self.grab.x, root.y + y - self.grab.y)
        end

        return false
    end)

    handle:Subscribe(ui.Hook.ONRELEASE, dragFollow.ReleaseHandler(handle, stopDrag))
    handle:Subscribe(ui.Hook.ONDRAGCOMPLETE, dragFollow.ReleaseHandler(handle, stopDrag))
end

--- Sets what's called when a drag ends. A drag moves the layer from 0, 0,
--- so the group's point moved as far as the layer did.
---@param callback fun(x: number, y: number) Gets the group's new x, y: from its anchor, or its parent's point.
function Group:SetOnMoved(callback)
    self.onMoved = function(movedX, movedY)
        local x, y = self.point.x + movedX, self.point.y + movedY
        local outer = self.groupPoint
        if outer ~= nil then
            local scale = outer.scale
            callback(anchors.ScreenDelta(scaling.Unscale(x - outer.x, scale), scaling.Unscale(y - outer.y, scale)))
        else
            callback(anchors.FromScreen(self.anchor, x, y, NO_SIZE, NO_SIZE, self.width, self.height))
        end
    end
end

--- Places the group's point from its aura and restyles the box. At the top
--- level its anchor and x/y place the point as an aura's would (for a point
--- with no size); in another group, x/y is an offset from that group's
--- point, at that group's scale. Its own scale applies to its contents.
---@param aura GroupOptions
function Group:Apply(aura)
    self.width, self.height = self.parent.width, self.parent.height
    self.root:SetSize(self.width, self.height)
    self.root:SetPos(0, 0)
    self.anchor = aura.anchor
    local x, y
    local outer = self.groupPoint
    local outerScale = scaling.Of(self)
    if outer ~= nil then
        local dx, dy = anchors.ScreenDelta(aura.x or 0, aura.y or 0)
        x, y = outer.x + scaling.Length(dx, outerScale), outer.y + scaling.Length(dy, outerScale)
    else
        x, y = anchors.ToScreen(aura.anchor, aura.x or 0, aura.y or 0, NO_SIZE, NO_SIZE, self.width, self.height)
    end

    local scale = outerScale * groupOptions.Scale(aura.scale)
    -- A new table only when it moves or rescales: the manager re-applies the
    -- contents when their group's point is a different table.
    local point = self.point
    if point == nil or point.x ~= x or point.y ~= y or point.scale ~= scale then
        self.point = { x = x, y = y, scale = scale }
    end

    self.label.content = gameText.Plain(aura.name)
    self.movable = aura.unlocked == true

    if not self.movable then
        self.grab = nil
        dragFollow.Cancel(self.handle)
    end

    self.handle.hidden = not self.movable
    self.handle.enabled = self.movable
    self.handle.clickthrough = not self.movable
    self:layoutHandle()
end

--- Sets the box around the group's contents.
---@param left number? The contents' box, in the group's coordinates; nil for an empty group (its box then sits on its point).
---@param top number?
---@param right number?
---@param bottom number?
function Group:SetBounds(left, top, right, bottom)
    self.bounds = left ~= nil and { left = left, top = top, right = right, bottom = bottom } or nil
    self:layoutHandle()
end

--- The contents' box in the parent's coordinates, for a group around this one.
---@return number? left nil for an empty group.
---@return number? top
---@return number? right
---@return number? bottom
function Group:GetBounds()
    local bounds = self.bounds
    if bounds == nil then
        return nil
    end

    local x, y = self.root.x or 0, self.root.y or 0
    return bounds.left + x, bounds.top + y, bounds.right + x, bounds.bottom + y
end

--- Places the box around the contents (with room for the name above), or
--- on the point for an empty group.
---@private
function Group:layoutHandle()
    local left, top, right, bottom
    local bounds = self.bounds
    if bounds ~= nil then
        left, top = bounds.left - HANDLE_MARGIN, bounds.top - HANDLE_MARGIN - LABEL_HEIGHT
        right, bottom = bounds.right + HANDLE_MARGIN, bounds.bottom + HANDLE_MARGIN
    else
        left = self.point.x - MIN_HANDLE_WIDTH // 2
        top = self.point.y - MIN_HANDLE_HEIGHT // 2
        right, bottom = left + MIN_HANDLE_WIDTH, top + MIN_HANDLE_HEIGHT
    end

    local width = math.max(MIN_HANDLE_WIDTH, right - left)
    local height = math.max(MIN_HANDLE_HEIGHT, bottom - top)
    self.handle:SetPos(math.floor(left), math.floor(top))
    self.handle:SetSize(width, height)
    self.backdrop:SetSize(width, height)
    self.frame:Layout(width, height, BORDER)
    self.label:SetPos(0, BORDER + LABEL_GAP)
    self.label:SetSize(width, LABEL_HEIGHT)
end

--- Groups show no value.
function Group:SetValue()
end

--- Destroys the group's display. Its contents are in its layer, so they go too.
function Group:Destroy()
    self.root:Destroy()
    self.root = nil
end

return Group
