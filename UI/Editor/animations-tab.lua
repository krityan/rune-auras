-- The aura editor's Animations tab: a section per event (see aura-events)
-- with the animation the aura plays when it happens, its options and a
-- button to preview it.

local auraStore = require("Auras/Store/aura-store")
local animations = require("Auras/Registries/animations")
local auraEvents = require("Auras/Registries/aura-events")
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

--- Adds an event's section contents: the animation dropdown, and while one
--- is picked its options and Preview.
---@param view EditorView
---@param aura Aura
---@param event AuraEvent
---@param edit fun(change: fun(aura: Aura), rebuild: boolean?)
---@param preview fun(eventID: AuraEventID)
local function buildEvent(view, aura, event, edit, preview)
    local setting = aura.animations and aura.animations[event.id]

    -- No label: the tab and the section's title already say what it picks.
    choiceCombo.Add(view, {
        choices = kindChoices(event.id),
        value = setting and setting.kind or NONE,
        missingLabel = "Not listed",
        onChange = function(kindID)
            local kind = animations.Kind(kindID)
            edit(function(stored)
                setAnimation(stored, event.id, kind and animations.NewSetting(kind))
            end, REBUILD)
        end,
    })

    if setting == nil then
        return
    end

    numberInput.Add(view, {
        label = "Duration (milliseconds)",
        value = setting.durationMs,
        min = animations.MIN_MS,
        max = animations.MAX_MS,
        step = DURATION_STEP_MS,
        slider = true,
        onChange = function(value)
            edit(function(stored) stored.animations[event.id].durationMs = value end)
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
                edit(function(stored) stored.animations[event.id].count = value end)
            end,
        })
    end

    if kind ~= nil and kind.hasColour then
        colourInput.Add(view, {
            label = "Colour",
            value = animations.FlashColour(setting),
            windowTitle = "Flash colour",
            onChange = function(colour)
                edit(function(stored) stored.animations[event.id].colour = colour end)
            end,
        })
    end

    if kind ~= nil and kind.hasSide then
        choiceCombo.Add(view, {
            label = event.id == "show" and "Comes in from" or "Goes out to",
            choices = animations.SIDES,
            value = setting.side or animations.DEFAULT_SIDE,
            onChange = function(sideID)
                edit(function(stored) stored.animations[event.id].side = sideID end)
            end,
        })
    end

    view:AddFancyButton("Preview", function()
        preview(event.id)
    end, { width = PREVIEW_BUTTON_WIDTH, marginTop = ITEM_GAP })
end

--- Builds the tab for an aura: a section for each event it can have.
---@param aura Aura
---@param context EditorTabContext
function animationsTab.Build(aura, context)
    local auraID = aura.id

    --- Makes a change to the aura, then saves and reports it.
    ---@param change fun(aura: Aura)
    ---@param rebuild boolean? Rebuild the tab after, for a change that adds or removes controls.
    local function edit(change, rebuild)
        auraStore.Edit(auraID, change)
        context.onChanged()

        if rebuild then
            context.requestRebuild()
        end
    end

    --- Plays the aura's animation for an event on screen now.
    ---@param eventID AuraEventID
    local function preview(eventID)
        context.previewAnimation(auraID, eventID)
    end

    for _, event in ipairs(auraEvents.EVENTS) do
        if auraEvents.Applies(aura, event) then
            context.section("animation_" .. event.id, event.label, function(view)
                buildEvent(view, aura, event, edit, preview)
            end)
        end
    end
end

return animationsTab
