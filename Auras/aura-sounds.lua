-- Aura sounds: plays each aura's sound for an event (see aura-events), as an
-- event listener, and for the editor's preview.

local auraEvents = require("Auras/Registries/aura-events")
local sounds = require("Auras/Registries/sounds")
local gameApi = require("GameData/game-api")

local auraSounds = {}

--- Plays a sound setting now.
---@param setting SoundSetting
local function play(setting)
    gameApi.PlaySound(setting.sound, sounds.Bus(setting))
end

--- Plays an aura's sound when an event happens to it, if it has one.
---@type AuraEventListener
local function onAuraEvent(aura, eventID)
    local setting = aura.sounds and aura.sounds[eventID]
    if setting ~= nil then
        play(setting)
    end
end

auraEvents.Subscribe(onAuraEvent)

--- Plays an aura's sound for an event now, so it can be heard while it's
--- set up. Does nothing if it has none for the event.
---@param aura Aura
---@param eventID AuraEventID
function auraSounds.Preview(aura, eventID)
    onAuraEvent(aura, eventID)
end

return auraSounds
