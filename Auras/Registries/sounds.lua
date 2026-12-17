-- Sounds: the SoundSetting record an aura plays for an event (see
-- aura-events), the channels it can play on, and checking settings.

local auraEvents = require("Auras/Registries/aura-events")

local sounds = {}

--- The game sound an aura plays for one event.
---@class SoundSetting
---@field sound integer The game sound's id.
---@field channel SoundChannelID? The channel it plays on; nil for DEFAULT_CHANNEL.

---@alias SoundChannelID "effects"|"ambient"|"music"|"voice"|"master"

--- A channel: one of the game's audio buses. Its volume setting in the
--- game's options is how loud the sound plays (see gameApi.PlaySound).
---@class SoundChannel
---@field id SoundChannelID
---@field label string
---@field bus string Its audio.AudioBus name.

---@type SoundChannel[]
sounds.CHANNELS = {
    { id = "effects", label = "Sound effects", bus = "SFX" },
    { id = "ambient", label = "Ambient", bus = "AMBIENT" },
    { id = "music", label = "Music", bus = "MUSIC" },
    { id = "voice", label = "Voice over", bus = "VOICEOVER" },
    { id = "master", label = "Master", bus = "MASTER" },
}
sounds.DEFAULT_CHANNEL = "effects"

---@type table<SoundChannelID, SoundChannel>
local CHANNELS_BY_ID = {}
for _, channel in ipairs(sounds.CHANNELS) do
    CHANNELS_BY_ID[channel.id] = channel
end

---@type table<AuraEventID, boolean>
local EVENT_IDS = {}
for _, event in ipairs(auraEvents.EVENTS) do
    EVENT_IDS[event.id] = true
end

--- A new setting for a sound, on the default channel.
---@param soundID integer
---@return SoundSetting
function sounds.NewSetting(soundID)
    return { sound = soundID }
end

--- The audio bus a setting plays on.
---@param setting SoundSetting
---@return string bus An audio.AudioBus name.
function sounds.Bus(setting)
    local channel = CHANNELS_BY_ID[setting.channel] or CHANNELS_BY_ID[sounds.DEFAULT_CHANNEL]
    return channel.bus
end

--- A setting as the plugin holds it: a whole sound id above 0 and a known
--- channel. A volume, which older saves have, is dropped.
---@param value any A saved or imported setting.
---@return SoundSetting? setting nil if it can't be one.
local function cleanSetting(value)
    if type(value) ~= "table" then
        return nil
    end

    local soundID = math.tointeger(value.sound)
    if soundID == nil or soundID <= 0 then
        return nil
    end

    local channel = nil
    if CHANNELS_BY_ID[value.channel] ~= nil then
        channel = value.channel
    end

    return { sound = soundID, channel = channel }
end

--- An aura's sounds as the plugin holds them, from a save or an import
--- (which may be damaged or hand-edited): only known events with a setting.
---@param value any
---@return table<AuraEventID, SoundSetting>? settings nil if there are none.
function sounds.Clean(value)
    if type(value) ~= "table" then
        return nil
    end

    local settings = {}
    for eventID, setting in pairs(value) do
        if EVENT_IDS[eventID] then
            settings[eventID] = cleanSetting(setting)
        end
    end

    if next(settings) == nil then
        return nil
    end

    return settings
end

return sounds
