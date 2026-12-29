-- Placement shared by the display types: anchored positioning inside the
-- game area (or from a group's point), dragging while unlocked, and hiding.
-- It mixes in animation-player, which plays animations through it.

local anchors = require("Auras/Helpers/anchors")
local animationPlayer = require("Auras/Displays/Parts/animation-player")
local dragFollow = require("Auras/Displays/Parts/drag-follow")
local maths = require("Auras/Helpers/maths")
local rectangles = require("Auras/Displays/Parts/rectangles")
local scaling = require("Auras/Displays/Parts/scaling")

local clamp = maths.Clamp

local placement = {}

-- The gold an unlocked (draggable) display is outlined in, and a group's box.
placement.UNLOCKED_RGBA = 0xF2C66DFF
-- The outline sits this far outside the display, so it's easy to find
-- without covering the display's colours.
local UNLOCKED_OUTLINE_WIDTH = 1

--- The fields placement reads and writes on a display. The display keeps
--- root, parent, width and height up to date; placement sets the rest.
---@class Placed: Display, AnimatedDisplay
---@field parent userdata The layer it's drawn in.
---@field width number
---@field height number
---@field groupPoint GroupPoint? Its group's point; nil at the top level.
---@field layoutManaged boolean? In a dynamic group, which positions it (SetLayoutPos), so its anchor and dragging are ignored.
---@field anchor AnchorID? The anchor it was last placed from.
---@field movable boolean? Whether it's unlocked and can be dragged.
---@field grab { x: number, y: number }? Where a drag took hold of it, relative to it.
---@field onMoved fun(x: number, y: number)? Called with the new offset when a drag ends.
---@field selfHidden boolean? The display hiding itself (e.g. while empty).
---@field forceShown boolean? Shown whatever its hide options say: it's in a dynamic group that's unlocked (see SetForceShown).
---@field rootHidden boolean? Whether the root is hidden now.
---@field needsRestack boolean? Set when it's shown again; the aura manager restacks from it and clears it.
---@field partsMade boolean? Set by a display (Icon, Orb, Bar, Segmented bar) whose part was made or shown again, so the aura manager calls RaiseParts next frame.
---@field overlay TextNodes? Drawn beside the root rather than in it, so it isn't clipped to the box (value texts); moved, hidden and raised with the root.
---@field overlayX number? Where the overlay's box starts in the root (a Bar's body beside its icon).
---@field overlayY number?
---@field unlockedOutline userdata? The outline around it while unlocked, in the parent beside the root (which would clip it); stacked after the root and overlay.
---@field placedX number? Where its top-left corner rests in the parent, before an animation moves it.
---@field placedY number?
---@field offsetX integer? How far an animation has moved it from its place; nil for not at all.
---@field offsetY integer?
---@field lingersOnHide boolean? Its aura has a Disappear animation, so hiding waits for it (see SetLingersOnHide).
---@field lingering boolean? Hidden by its hide options, but still drawn until its Disappear animation ends.
---@field leaving boolean? Its aura unloaded or was turned off: drawn as it is until its Disappear animation ends, then hidden until it's destroyed (see SetLeaving).

--- Fits the unlocked outline around the root.
---@param self Placed
local function syncOutline(self)
    local outline = self.unlockedOutline
    if outline == nil then
        return
    end

    local width = UNLOCKED_OUTLINE_WIDTH
    outline:SetPos((self.root.x or 0) - width, (self.root.y or 0) - width)
    outline:SetSize((self.width or 0) + width * 2, (self.height or 0) + width * 2)
end

--- Moves the overlay and the unlocked outline to the root's place. A newly
--- made overlay layer lands on top of everything, so it asks to be
--- restacked.
---@param self Placed
local function syncOverlay(self)
    syncOutline(self)

    local overlay = self.overlay
    if overlay == nil then
        return
    end

    overlay:MoveTo(self.root.x + (self.overlayX or 0), self.root.y + (self.overlayY or 0))

    if overlay.layerMade then
        overlay.layerMade = nil
        self.needsRestack = true
    end
end

--- Brings the display to the front, its overlay and outline with it.
---@param self Placed
local function raise(self)
    self.root:MoveToFront()

    if self.overlay ~= nil then
        self.overlay:MoveToFront()
    end

    if self.unlockedOutline ~= nil then
        self.unlockedOutline:MoveToFront()
    end
end

--- The offset a display's position is from its anchor (or its group's
--- point, at the group's scale of 1), to report when a drag ends.
---@param self Placed
---@return integer x
---@return integer y
local function draggedOffset(self)
    local x, y = self:Position()
    local point = self.groupPoint
    if point ~= nil then
        local offsetX, offsetY = anchors.ToPoint(self.anchor, x, y, self.width, self.height, point.x, point.y)
        local scale = scaling.Of(self)
        return scaling.Unscale(offsetX, scale), scaling.Unscale(offsetY, scale)
    end

    return anchors.FromScreen(self.anchor, x, y, self.width, self.height, self.parent.width, self.parent.height)
end

--- Lets an unlocked display be dragged. It follows the cursor (see
--- drag-follow); without a mouse, ONHOLD moves it from hook coordinates,
--- which are relative to the display. Call once, after creating self.root.
---@param self Placed
local function bindDrag(self)
    local root = self.root
    local function stopDrag()
        if self.grab == nil then
            return true
        end

        self.grab = nil
        dragFollow.Cancel(root)

        if self.onMoved ~= nil then
            self.onMoved(draggedOffset(self))
        end

        return false
    end

    root:Subscribe(ui.Hook.ONCLICK, function(_, x, y)
        if not self.movable or self.layoutManaged then
            return true
        end

        self.grab = { x = x, y = y }
        raise(self)
        dragFollow.Start(root, root, x, function(left, top) self:moveTo(left, top) end, stopDrag)
        return false
    end)

    root:Subscribe(ui.Hook.ONHOLD, function(_, x, y)
        if self.grab == nil then
            return true
        end

        if not dragFollow.IsFollowing(root) then
            self:moveTo(root.x + x - self.grab.x, root.y + y - self.grab.y)
        end

        return false
    end)

    root:Subscribe(ui.Hook.ONRELEASE, dragFollow.ReleaseHandler(root, stopDrag))
    root:Subscribe(ui.Hook.ONDRAGCOMPLETE, dragFollow.ReleaseHandler(root, stopDrag))
end

--- Where the display's top-left corner rests in its parent, leaving out
--- how far an animation has moved it.
---@param self Placed
---@return number x
---@return number y
local function position(self)
    return self.placedX or self.root.x, self.placedY or self.root.y
end

--- Puts the root at its place plus the animation's offset, and the overlay
--- and outline with it.
---@param self Placed
local function positionRoot(self)
    local x, y = self.placedX + (self.offsetX or 0), self.placedY + (self.offsetY or 0)
    if x ~= self.root.x or y ~= self.root.y then
        self.root:SetPos(x, y)
    end

    -- Also when only the overlay's place in the root moved.
    syncOverlay(self)
end

--- Places the display's top-left corner, keeping it inside the game area.
---@param self Placed
---@param left number
---@param top number
local function moveTo(self, left, top)
    self.placedX = math.floor(clamp(left, 0, math.max(0, self.parent.width - self.width)))
    self.placedY = math.floor(clamp(top, 0, math.max(0, self.parent.height - self.height)))
    positionRoot(self)
end

--- Moves the display to the aura's anchored offset or, in a group, to its
--- offset from the group's point at the group's scale, unless a dynamic
--- group places it. Call in Apply, after sizing self.root.
---@param self Placed
---@param aura Aura
local function place(self, aura)
    if self.layoutManaged then
        return
    end

    self.anchor = aura.anchor
    local point = self.groupPoint
    if point ~= nil then
        local scale = scaling.Of(self)
        local x, y = (aura.x or 0) * scale, (aura.y or 0) * scale
        self:moveTo(anchors.FromPoint(aura.anchor, x, y, self.width, self.height, point.x, point.y))
    else
        self:moveTo(anchors.ToScreen(aura.anchor, aura.x or 0, aura.y or 0,
            self.width, self.height, self.parent.width, self.parent.height))
    end
end

--- Destroys the unlocked outline, if any. The display's Destroy (and a
--- failed new) calls it, as the outline isn't in the root.
---@param self Placed
local function destroyOutline(self)
    if self.unlockedOutline ~= nil then
        self.unlockedOutline:Destroy()
        self.unlockedOutline = nil
    end
end

--- Unlocks or locks the display. An unlocked one catches clicks so it can be
--- dragged, and is outlined; a locked one lets them through to the game.
--- Call in Apply.
---@param self Placed
---@param movable boolean?
local function setMovable(self, movable)
    self.movable = movable == true
    self.root.enabled = self.movable
    self.root.clickthrough = not self.movable

    if not self.movable then
        self.grab = nil
        dragFollow.Cancel(self.root)
        destroyOutline(self)
        return
    end

    if self.unlockedOutline == nil then
        -- At the game's limit on interface parts it goes without, rather
        -- than leaving the rest of the display's Apply undone.
        local made, outline = pcall(rectangles.Outline, self.parent, placement.UNLOCKED_RGBA)
        if not made then
            return
        end

        outline.outlineThickness = UNLOCKED_OUTLINE_WIDTH
        outline.hidden = self.rootHidden == true
        self.unlockedOutline = outline
        -- A new component lands on top of everything.
        self.needsRestack = true
    end

    syncOutline(self)
end

--- Hides or shows the root, its overlay and outline. Shown again, it loses
--- its place in the stack, so it asks the aura manager to restack
--- (`needsRestack`).
---@param self Placed
---@param hidden boolean
local function setRootHidden(self, hidden)
    if hidden == self.rootHidden then
        return
    end

    self.rootHidden = hidden
    self.root.hidden = hidden

    if self.overlay ~= nil then
        self.overlay:SetHidden(hidden)
    end

    if self.unlockedOutline ~= nil then
        self.unlockedOutline.hidden = hidden
    end

    if not hidden then
        self.needsRestack = true
    end
end

--- Hides or shows the whole display: shown while forced (see
--- SetForceShown), otherwise the display's hide options decide. With a
--- Disappear animation, hiding waits for it: the display lingers, and
--- StepAnimation hides it when the animation ends. A leaving display is
--- left as it is (see SetLeaving).
---@param self Placed
local function updateHidden(self)
    if self.leaving then
        return
    end

    local hidden = not self.forceShown and self.selfHidden == true
    local startsLingering = hidden and not self.rootHidden and self.lingersOnHide
    if startsLingering then
        self.lingering = true
        return
    end

    self.lingering = nil
    setRootHidden(self, hidden)
end

--- The display hiding itself (e.g. while empty).
---@param self Placed
---@param hidden boolean
local function setHidden(self, hidden)
    self.selfHidden = hidden
    updateHidden(self)
end

--- Shows the display whatever its hide options say, or
--- leaves them to decide again, from the aura manager: an unlocked dynamic
--- group shows all its contents, so its whole layout can be seen and its
--- box fits all of it. Unlike unlocking, it doesn't make the display
--- draggable, and the display's hide decision is kept for when it ends.
---@param self Placed
---@param shown boolean
local function setForceShown(self, shown)
    if shown == (self.forceShown == true) then
        return
    end

    self.forceShown = shown
    updateHidden(self)
end

--- Puts the display's top-left corner at x, y in its parent, for a dynamic
--- group laying out its contents.
---@param self Placed
---@param x number
---@param y number
local function setLayoutPos(self, x, y)
    self.placedX, self.placedY = math.floor(x), math.floor(y)
    positionRoot(self)
end

--- Whether the display shows: not hidden, and not lingering or leaving on
--- its way out.
---@param self Placed
---@return boolean
local function isVisible(self)
    return not self.rootHidden and not self.lingering and not self.leaving
end

--- Marks the display as leaving, from the aura manager when its aura
--- unloads or is turned off but stays mounted for its Disappear animation;
--- or as staying, when it shows again meanwhile, which hands hiding back to
--- its hide options.
---@param self Placed
---@param leaving boolean
local function setLeaving(self, leaving)
    self.leaving = leaving or nil

    if not leaving then
        updateHidden(self)
    end
end

--- Whether hiding the display waits for a Disappear animation, from the
--- aura manager as the aura changes.
---@param self Placed
---@param lingers boolean
local function setLingersOnHide(self, lingers)
    self.lingersOnHide = lingers
end

--- Moves the display from its place by an animation's offset.
---@param self Placed
---@param offsetX integer
---@param offsetY integer
local function setOffset(self, offsetX, offsetY)
    if offsetX == (self.offsetX or 0) and offsetY == (self.offsetY or 0) then
        return
    end

    self.offsetX, self.offsetY = offsetX, offsetY

    if self.placedX ~= nil then
        positionRoot(self)
    end
end

--- Whether the display is hidden but still drawn until an animation ends:
--- lingering (its hide options hid it) or leaving (its aura unloaded).
---@param self Placed
---@return boolean
local function isWaitingToHide(self)
    return self.lingering == true or self.leaving == true
end

--- Hides a display that was waiting for its Disappear animation (see
--- isWaitingToHide), from the animation player when it ends.
---@param self Placed
local function hideAfterAnimation(self)
    self.lingering = nil
    setRootHidden(self, true)
end

--- Sets what's called when a drag ends.
---@param self Placed
---@param callback fun(x: number, y: number) Gets the new offset from the aura's anchor (or its group's point).
local function setOnMoved(self, callback)
    self.onMoved = callback
end

--- Mixes the placement methods into a display class: bindDrag, moveTo, place,
--- setMovable, destroyOutline, setHidden and syncOverlay for the display to
--- use, setOffset, isWaitingToHide and hideAfterAnimation for the animation
--- player (mixed in too), and the capitalised ones for the aura manager and
--- dynamic groups.
---@param class table The display's metatable.
function placement.Mixin(class)
    class.bindDrag = bindDrag
    class.moveTo = moveTo
    class.place = place
    class.setMovable = setMovable
    class.destroyOutline = destroyOutline
    class.setHidden = setHidden
    -- For a display whose overlay moved within it (a Segmented bar's text),
    -- or that resized outside moveTo.
    class.syncOverlay = syncOverlay
    class.SetForceShown = setForceShown
    class.SetLayoutPos = setLayoutPos
    class.SetOnMoved = setOnMoved
    class.Position = position
    class.IsVisible = isVisible
    class.SetLingersOnHide = setLingersOnHide
    class.SetLeaving = setLeaving
    class.setOffset = setOffset
    class.isWaitingToHide = isWaitingToHide
    class.hideAfterAnimation = hideAfterAnimation
    animationPlayer.Mixin(class)
end

return placement
