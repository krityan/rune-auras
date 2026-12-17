-- Aura animations: plays each aura's animation for an event (see
-- aura-events) on its display, as an event listener, and starts End's
-- early so it finishes as the source's timer runs out, unless it's set to
-- play after.

local animations = require("Auras/Registries/animations")
local auraEvents = require("Auras/Registries/aura-events")
local dataSources = require("Auras/Registries/data-sources")
local gameClock = require("GameData/Trackers/game-clock")

local auraAnimations = {}

---@type table<Placed, boolean> Displays whose End animation was started ahead of the timer (see Update), so the End event doesn't start it again. Weak, so it goes with the display.
local endsStartedEarly = setmetatable({}, { __mode = "k" })

--- Plays an aura's animation for an event on its display now, if it has
--- one and the Logic tick is known.
---@param aura Aura
---@param eventID AuraEventID
---@param display Placed
local function play(aura, eventID, display)
    local setting = aura.animations and aura.animations[eventID]
    local tick = gameClock.LogicTick()
    if setting ~= nil and tick ~= nil then
        display:PlayAnimation(setting, eventID, tick)
    end
end

--- Plays an aura's animation when an event happens to it, unless its End
--- animation was already started ahead of the timer. A new run (Start)
--- hasn't had its End started yet, whatever happened to the last run's.
---@type AuraEventListener
local function onAuraEvent(aura, eventID, display)
    if eventID == "start" then
        endsStartedEarly[display] = nil
    elseif eventID == "finish" and endsStartedEarly[display] then
        endsStartedEarly[display] = nil
        return
    end

    play(aura, eventID, display)
end

auraEvents.Subscribe(onAuraEvent)

--- Whether an aura disappears with an animation. Not while it's unlocked:
--- it always shows then, so it can be found and moved.
---@param aura Aura
---@return boolean
function auraAnimations.HasHideAnimation(aura)
    return aura.animations ~= nil and aura.animations.hide ~= nil and not aura.unlocked
end

--- Whether a source has a timer an End animation can finish with: timed,
--- and not only on or off.
---@param source DataSource?
---@return boolean
function auraAnimations.HasTimer(source)
    return source ~= nil and source.timed == true and not source.onOff
end

--- Whether a source is counting down to its end: it has a timer, on its
--- last countdown (an ability with a second charge times each charge's
--- return, and only the last ends it).
---@param sourceID string?
---@return boolean
local function countsDownToEnd(sourceID)
    local source = dataSources.Get(sourceID)
    if not auraAnimations.HasTimer(source) then
        return false
    end

    return source.isLastCountdown == nil or source.isLastCountdown()
end

--- Starts an aura's End animation ahead of its timer running out, so it
--- finishes as the timer reaches 0, unless it's set to play after (then
--- the End event plays it, as for a source without a timer). Started part
--- way in when the time left is already shorter than the animation. A
--- timer that's refreshed (a buff renewed) can start it again near its new
--- end. The End event still fires when the source ends, for any other
--- listener; this one skips the animation then. Call each draw.
---@param aura Aura
---@param display Placed
---@param sourceID string?
---@param secondsLeft number? The source's current value: its time left.
function auraAnimations.Update(aura, display, sourceID, secondsLeft)
    local setting = aura.animations and aura.animations[animations.END_EVENT]
    local tick = gameClock.LogicTick()
    local canStart = setting ~= nil and tick ~= nil and secondsLeft ~= nil and secondsLeft > 0
    if not canStart then
        return
    end

    local startsEarly = not animations.PlaysAfterTimer(setting) and countsDownToEnd(sourceID)
    if not startsEarly then
        return
    end

    local leadSeconds = setting.durationMs / gameClock.MS_PER_SECOND
    if secondsLeft > leadSeconds then
        endsStartedEarly[display] = nil
        return
    end

    if endsStartedEarly[display] then
        return
    end

    endsStartedEarly[display] = true
    local playedTicks = math.floor((leadSeconds - secondsLeft) * gameClock.LOGIC_TICKS_PER_SECOND + 0.5)
    display:PlayAnimation(setting, animations.END_EVENT, tick - playedTicks)
end

--- Plays an aura's animation for an event now, so it can be seen while
--- it's set up. A Disappear animation ends with the display shown again.
---@param aura Aura
---@param eventID AuraEventID
---@param display Placed
function auraAnimations.Preview(aura, eventID, display)
    play(aura, eventID, display)
end

return auraAnimations
