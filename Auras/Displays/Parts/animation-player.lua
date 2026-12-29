-- Playing animations on a display: two at once (one taking it in or out,
-- one on it as it is), its opacity (see fading), its flash overlay, and
-- its offset and hiding through placement, which mixes it in.

local animations = require("Auras/Registries/animations")
local fading = require("Auras/Displays/Parts/fading")
local gameClock = require("GameData/Trackers/game-clock")
local rectangles = require("Auras/Displays/Parts/rectangles")
local scaling = require("Auras/Displays/Parts/scaling")

local animationPlayer = {}

local RGB_BITS, ALPHA_BITS = 0xFFFFFF00, 0xFF
local TRANSPARENT = 0x00000000

--- An animation playing on a display.
---@class PlayingAnimation
---@field setting AnimationSetting
---@field eventID AuraEventID What it's playing for.
---@field startTick integer The Logic tick it started on.
---@field durationTicks integer

--- The fields the player keeps on a display (see Placed).
---@class AnimatedDisplay
---@field visibilityAnimation PlayingAnimation? The Appear or Disappear animation playing; nil for none.
---@field dataAnimation PlayingAnimation? Any other event's animation playing; nil for none. It plays alongside the other (see slotFor).
---@field alpha number? The opacity an animation gave it; nil for opaque.
---@field fade FadeState? What fading did to the root's parts; made with the first fade.
---@field flashOverlay userdata? The rectangle a Flash blinks over the root; made with the first flash, then left transparent between flashes.
---@field flashShowing boolean? Whether the flash overlay is showing a flash, so it's left alone while it isn't.

---@alias AnimationSlot "visibilityAnimation"|"dataAnimation"

--- Sets the display's opacity, its overlay's with it. Unchanged, it's left
--- alone unless a part has changed since and has to be faded again.
---@param self Placed
---@param alpha number
---@param partsChanged boolean A part was redrawn at full opacity since the last fade (the flash overlay).
local function setAlpha(self, alpha, partsChanged)
    if alpha == (self.alpha or 1) and not partsChanged then
        return
    end

    self.alpha = alpha
    self.fade = self.fade or fading.NewState()
    fading.Apply(self.root, self.fade, alpha)

    if self.overlay ~= nil then
        self.overlay:SetAlpha(alpha)
    end
end

--- Shows a flash over the display. The overlay is made the first time the
--- display flashes, and left transparent between flashes, when it's left
--- alone. Parts the display makes or raises later (an Icon's swipe, made as
--- it goes on cooldown and raised the next frame) land above it, so it's
--- brought to the front every step it shows; one made this frame is on top
--- already.
---@param self Placed
---@param strength number 0 (none) to 1 (the colour's full alpha).
---@param colour integer 0xRRGGBBAA.
local function setFlash(self, strength, colour)
    local isShowing = strength > 0
    if not isShowing and not self.flashShowing then
        return
    end

    local overlay = self.flashOverlay
    if overlay == nil then
        -- At the game's limit on interface parts it goes without.
        local made, rectangle = pcall(rectangles.Filled, self.root, TRANSPARENT)
        if not made then
            return
        end

        overlay = rectangle
        overlay:SetPos(0, 0)
        self.flashOverlay = overlay
    elseif isShowing then
        overlay:MoveToFront()
    end

    self.flashShowing = isShowing
    overlay:SetSize(self.width or 0, self.height or 0)
    overlay.rgba = (colour & RGB_BITS) | math.floor(strength * (colour & ALPHA_BITS) + 0.5)
end

--- How far through an animation is, 0 to 1.
---@param animation PlayingAnimation
---@param tick integer The Logic tick now.
---@return number
local function progressOf(animation, tick)
    return math.min(1, math.max(0, (tick - animation.startTick) / animation.durationTicks))
end

--- The slot an event's animation plays in. Appear and Disappear take the
--- display in or out, while the others play on it as it is, so one of each
--- can play at once: an ability that appears as it goes on cooldown plays
--- both.
---@param eventID AuraEventID
---@return AnimationSlot
local function slotFor(eventID)
    if animations.TakesInOrOut(eventID) then
        return "visibilityAnimation"
    end

    return "dataAnimation"
end

--- Starts an animation, from the aura manager when an event happens,
--- replacing the one in its slot (see slotFor). An Appear that turns back a
--- Disappear partway (shown again while fading out), or the reverse, starts
--- as far in as the other had come, so it doesn't jump.
---@param self Placed
---@param setting AnimationSetting
---@param eventID AuraEventID
---@param tick integer The Logic tick now.
local function playAnimation(self, setting, eventID, tick)
    local slot = slotFor(eventID)
    local durationTicks = math.max(1, setting.durationMs * gameClock.LOGIC_TICKS_PER_SECOND // gameClock.MS_PER_SECOND)
    local startTick = tick
    local playing = self[slot]
    local turnsBack = slot == "visibilityAnimation" and playing ~= nil and playing.eventID ~= eventID
    if turnsBack then
        startTick = tick - math.floor((1 - progressOf(playing, tick)) * durationTicks + 0.5)
    end

    self[slot] = { setting = setting, eventID = eventID, startTick = startTick, durationTicks = durationTicks }
end

--- How a slot's animation looks at a tick (see animations.Sample), ending
--- it once it's done.
---@param self Placed
---@param slot AnimationSlot
---@param tick integer? nil ends it.
---@return number? alpha nil when nothing is playing in the slot.
---@return integer? offsetX
---@return integer? offsetY
---@return number? flash
local function sampleSlot(self, slot, tick)
    local animation = self[slot]
    if animation == nil then
        return nil
    end

    if tick == nil or progressOf(animation, tick) >= 1 then
        self[slot] = nil
        return nil
    end

    return animations.Sample(animation.setting, animation.eventID, progressOf(animation, tick))
end

--- Draws the animations playing as they are at a Logic tick, ending those
--- that are done. The two slots combine: opacities multiply and offsets add,
--- and a flash fades with the display, so it can't show over a display
--- that's still faded out. Shakes and slides move as far as the display's
--- group scale makes them (see scaling.Of). A display waiting to hide (see
--- placement's isWaitingToHide) hides when its Disappear animation ends,
--- or at once with none to wait for (the tick isn't known yet).
---@param self Placed
---@param tick integer? The Logic tick now; nil ends every animation.
local function stepAnimation(self, tick)
    local wasPlaying = self.visibilityAnimation ~= nil or self.dataAnimation ~= nil
    local waitsToHide = self:isWaitingToHide()
    if not wasPlaying and not waitsToHide then
        return
    end

    local alpha, offsetX, offsetY = 1, 0, 0
    local shownAlpha, shownX, shownY = sampleSlot(self, "visibilityAnimation", tick)
    if shownAlpha ~= nil then
        alpha, offsetX, offsetY = shownAlpha, shownX, shownY
    end

    local flash, flashColour = 0, TRANSPARENT
    local dataAnimation = self.dataAnimation
    local dataAlpha, dataX, dataY, dataFlash = sampleSlot(self, "dataAnimation", tick)
    if dataAlpha ~= nil then
        alpha, offsetX, offsetY = alpha * dataAlpha, offsetX + dataX, offsetY + dataY
        flash, flashColour = dataFlash, animations.FlashColour(dataAnimation.setting)
    end

    if waitsToHide and self.visibilityAnimation == nil then
        self:hideAfterAnimation()
    end

    -- The flash first: fading then scales it with the rest of the display,
    -- which it has to every step the flash shows over a faded display.
    setFlash(self, flash, flashColour)
    local flashOverFade = flash > 0 and alpha < 1
    setAlpha(self, alpha, flashOverFade)
    local scale = scaling.Of(self)
    self:setOffset(scaling.Length(offsetX, scale), scaling.Length(offsetY, scale))
end

--- Whether an animation for an event is playing.
---@param self Placed
---@param eventID AuraEventID
---@return boolean
local function isPlaying(self, eventID)
    local playing = self[slotFor(eventID)]
    return playing ~= nil and playing.eventID == eventID
end

--- Mixes the player's methods into a display class: PlayAnimation,
--- StepAnimation and IsPlaying for the aura manager. The class must have
--- placement's (setOffset, isWaitingToHide and hideAfterAnimation).
---@param class table The display's metatable.
function animationPlayer.Mixin(class)
    class.PlayAnimation = playAnimation
    class.StepAnimation = stepAnimation
    class.IsPlaying = isPlaying
end

return animationPlayer
