-- The aura editor's Sounds tab: a section per event (see aura-events), as
-- the Animations tab has, with the game sound the aura plays when it
-- happens, its channel, and a button to preview it. For several auras
-- edited together it shows the first's, and each change is made to all of
-- them (see event-edits).

local auraStore = require("Auras/Store/aura-store")
local auraEvents = require("Auras/Registries/aura-events")
local sounds = require("Auras/Registries/sounds")
local auraSounds = require("Auras/aura-sounds")
local eventEdits = require("UI/Editor/event-edits")
local choiceCombo = require("UI/Controls/choice-combo")
local soundPicker = require("UI/Controls/sound-picker")
local uiConstants = require("UI/ui-constants")

local soundsTab = {}

-- Passed to edit for a change that adds or removes controls, so the tab is rebuilt.
local REBUILD = true
local ITEM_GAP = uiConstants.ITEM_GAP
local PREVIEW_BUTTON_WIDTH = 120

--- Sets or clears an event's sound in an aura's sounds.
---@param aura Aura Changed in place.
---@param eventID AuraEventID
---@param setting SoundSetting? nil for none.
local function setSound(aura, eventID, setting)
    aura.sounds = aura.sounds or {}
    aura.sounds[eventID] = setting
end

--- Adds an event's section contents: the sound picker, and while a sound
--- is picked its channel and Preview.
---@param view EditorView
---@param aura Aura The aura, or the first of several.
---@param event AuraEvent
---@param context EditorTabContext
local function buildEvent(view, aura, event, context)
    local setting = aura.sounds and aura.sounds[event.id]
    local eventEdit = eventEdits.New(aura, event, "sounds", context)
    local edit = eventEdit.edit

    soundPicker.Add(view, {
        soundID = setting and setting.sound,
        onPick = function(soundID)
            edit(function(stored)
                -- A new sound keeps the channel picked for the old one.
                local kept = stored.sounds and stored.sounds[event.id]
                if soundID == nil then
                    setSound(stored, event.id, nil)
                elseif kept ~= nil then
                    kept.sound = soundID
                else
                    setSound(stored, event.id, sounds.NewSetting(soundID))
                end
            end, REBUILD)
        end,
    })

    if setting == nil then
        return
    end

    choiceCombo.Add(view, {
        label = "Channel",
        choices = sounds.CHANNELS,
        value = setting.channel or sounds.DEFAULT_CHANNEL,
        onChange = function(channelID)
            eventEdit.setOption("channel", channelID)
        end,
    })

    -- Only the one shown: several sounds at once would play over each other.
    view:AddFancyButton("Preview", function()
        local stored = auraStore.Get(aura.id)
        if stored ~= nil then
            auraSounds.Preview(stored, event.id)
        end
    end, { width = PREVIEW_BUTTON_WIDTH, marginTop = ITEM_GAP })
end

--- Builds the tab for an aura, or for several edited together: a section
--- for each event the first can have.
---@param aura Aura The aura, or the first of several.
---@param context EditorTabContext
function soundsTab.Build(aura, context)
    for _, event in ipairs(auraEvents.EVENTS) do
        if auraEvents.Applies(aura, event) then
            context.section("sound_" .. event.id, event.label, function(view)
                buildEvent(view, aura, event, context)
            end)
        end
    end
end

return soundsTab
