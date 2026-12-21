-- The aura editor's Animations tab: a section per event (see aura-events)
-- with the animation the aura plays when it happens, its options and a
-- button to preview it. For several auras edited together it shows the
-- first's, and each change is made to all of them (see event-edits).

local animations = require("Auras/Registries/animations")
local auraEvents = require("Auras/Registries/aura-events")
local dataSources = require("Auras/Registries/data-sources")
local auraAnimations = require("Auras/aura-animations")
local eventEdits = require("UI/Editor/event-edits")
local choiceCombo = require("UI/Controls/choice-combo")
local colourInput = require("UI/Controls/colour-input")
local numberInput = require("UI/Controls/number-input")
local uiConstants = require("UI/ui-constants")

local animationsTab = {}

-- Passed to edit for a change that adds or removes controls, so the tab is rebuilt.
local REBUILD = true
local ITEM_GAP = uiConstants.ITEM_GAP
local PREVIEW_BUTTON_WIDTH = 120
-- The duration slider snaps to this many milliseconds.
local DURATION_STEP_MS = 50
-- The animation dropdown's choice for no animation.
local NONE = "none"

--- The animation dropdown's choices for an event: none, then each kind
--- that can play for it.
---@param eventID AuraEventID
---@return Choice[]
local function kindChoices(eventID)
    local choices = { { id = NONE, label = "None" } }
    for _, kind in ipairs(animations.KindsFor(eventID)) do
        choices[#choices + 1] = { id = kind.id, label = kind.label }
    end

    return choices
end

--- Sets or clears an event's animation in an aura's animations.
---@param aura Aura Changed in place.
---@param eventID AuraEventID
---@param setting AnimationSetting? nil for none.
local function setAnimation(aura, eventID, setting)
    aura.animations = aura.animations or {}
    aura.animations[eventID] = setting
end

--- Whether an event's animation can play either side of the timer's end:
--- End, on a source that counts down to it.
---@param aura Aura
---@param eventID AuraEventID
---@return boolean
local function hasEndTiming(aura, eventID)
    return eventID == animations.END_EVENT and auraAnimations.HasTimer(dataSources.ForAura(aura))
end

--- Whether an aura's animation can take an option from the one shown as it
--- is: it's the same kind.
---@param setting AnimationSetting
---@param shown AnimationSetting
---@return boolean
local function isSameKind(setting, shown)
    return setting.kind == shown.kind
end

--- Adds an event's section contents: the animation dropdown, and while one
--- is picked its options and Preview.
---@param view EditorView
---@param aura Aura The aura, or the first of several.
---@param event AuraEvent
---@param context EditorTabContext
---@param preview fun(eventID: AuraEventID)
local function buildEvent(view, aura, event, context, preview)
    local setting = aura.animations and aura.animations[event.id]
    local eventEdit = eventEdits.New(aura, event, "animations", context, isSameKind)
    local edit, setOption = eventEdit.edit, eventEdit.setOption

    -- No label: the tab and the section's title already say what it picks.
    choiceCombo.Add(view, {
        choices = kindChoices(event.id),
        value = setting and setting.kind or NONE,
        missingLabel = "Not listed",
        onChange = function(kindID)
            local kind = animations.Kind(kindID)
            edit(function(stored)
                -- The timing is the event's, so it outlasts a change of kind.
                local oldSetting = stored.animations and stored.animations[event.id]
                local newSetting = kind and animations.NewSetting(kind)
                if newSetting ~= nil and oldSetting ~= nil then
                    newSetting.endTiming = oldSetting.endTiming
                end

                setAnimation(stored, event.id, newSetting)
            end, REBUILD)
        end,
    })

    if setting == nil then
        return
    end

    if hasEndTiming(aura, event.id) then
        choiceCombo.Add(view, {
            label = "Timing",
            choices = animations.END_TIMINGS,
            value = setting.endTiming or animations.DEFAULT_END_TIMING,
            onChange = function(timingID)
                setOption("endTiming", timingID)
            end,
        })
    end

    numberInput.Add(view, {
        label = "Duration (ms)",
        value = setting.durationMs,
        min = animations.MIN_MS,
        max = animations.MAX_MS,
        step = DURATION_STEP_MS,
        slider = true,
        onChange = function(value)
            setOption("durationMs", value)
        end,
    })

    local kind = animations.Kind(setting.kind)
    if kind ~= nil and kind.countLabel ~= nil then
        numberInput.Add(view, {
            label = kind.countLabel,
            value = setting.count or animations.DEFAULT_COUNT,
            min = animations.MIN_COUNT,
            max = animations.MAX_COUNT,
            step = 1,
            slider = true,
            onChange = function(value)
                setOption("count", value)
            end,
        })
    end

    if kind ~= nil and kind.hasColour then
        colourInput.Add(view, {
            label = "Colour",
            value = animations.FlashColour(setting),
            windowTitle = "Flash colour",
            onChange = function(colour)
                setOption("colour", colour)
            end,
        })
    end

    if kind ~= nil and kind.hasSide then
        choiceCombo.Add(view, {
            label = event.id == "show" and "Comes in from" or "Goes out to",
            choices = animations.SIDES,
            value = setting.side or animations.DEFAULT_SIDE,
            onChange = function(sideID)
                setOption("side", sideID)
            end,
        })
    end

    view:AddFancyButton("Preview", function()
        preview(event.id)
    end, { width = PREVIEW_BUTTON_WIDTH, marginTop = ITEM_GAP })
end

--- Builds the tab for an aura, or for several edited together: a section
--- for each event the first can have.
---@param aura Aura The aura, or the first of several.
---@param context EditorTabContext
function animationsTab.Build(aura, context)
    local auraIDs = context.shared ~= nil and context.shared.auraIDs or { aura.id }

    --- Plays each aura's animation for an event on screen now, all of
    --- them together for several, as a change is made to all of them.
    ---@param eventID AuraEventID
    local function preview(eventID)
        for _, auraID in ipairs(auraIDs) do
            context.previewAnimation(auraID, eventID)
        end
    end

    for _, event in ipairs(auraEvents.EVENTS) do
        if auraEvents.Applies(aura, event) then
            context.section("animation_" .. event.id, event.label, function(view)
                buildEvent(view, aura, event, context, preview)
            end)
        end
    end
end

return animationsTab
