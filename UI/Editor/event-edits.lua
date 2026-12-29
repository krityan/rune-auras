-- Editing one event's setting (an aura's animation or sound for it) from
-- the Animations and Sounds tabs. Each edit goes to the aura edited, or to
-- each of several edited together, where the tab shows the first's setting.

local auraStore = require("Auras/Store/aura-store")
local auraEvents = require("Auras/Registries/aura-events")

local eventEdits = {}

--- The ways a tab changes one event's setting.
---@class EventEdit
---@field edit fun(change: fun(aura: Aura), rebuild: boolean?) Changes each aura edited that the event can happen to, then saves and reports it; rebuild for a change that adds or removes controls.
---@field setOption fun(key: string, value: any) Sets one option of the event's setting on each aura edited (see eventEdits.New).

--- A copy of a setting (settings hold only plain values).
---@param setting table
---@return table
local function copySetting(setting)
    local copied = {}
    for key, value in pairs(setting) do
        copied[key] = value
    end

    return copied
end

--- The ways to change an event's setting under an aura field. An aura
--- whose setting doesn't match the one shown (or that has none) is given
--- a copy of it before setOption sets the option, so each ends up with
--- what the tab shows.
---@param aura Aura The aura, or the first of several: the one shown.
---@param event AuraEvent
---@param field "animations"|"sounds"
---@param context EditorTabContext
---@param canTakeOption (fun(setting: table, shown: table): boolean)? Whether a setting can take an option from the shown one as it is; nil: any can.
---@return EventEdit
function eventEdits.New(aura, event, field, context, canTakeOption)
    local shownID = aura.id

    --- See EventEdit.edit.
    ---@param change fun(aura: Aura)
    ---@param rebuild boolean?
    local function edit(change, rebuild)
        context.editAuras(function(stored)
            if auraEvents.Applies(stored, event) then
                change(stored)
            end
        end)

        context.onChanged()

        if rebuild then
            context.requestRebuild()
        end
    end

    --- See EventEdit.setOption. The option controls show only while the
    --- shown aura has a setting for the event.
    ---@param key string
    ---@param value any
    local function setOption(key, value)
        local shown = auraStore.Get(shownID)[field][event.id]
        edit(function(stored)
            local settings = stored[field] or {}
            local setting = settings[event.id]
            local needsCopy = setting == nil or (canTakeOption ~= nil and not canTakeOption(setting, shown))
            if needsCopy then
                setting = copySetting(shown)
                settings[event.id] = setting
                stored[field] = settings
            end

            setting[key] = value
        end)
    end

    return { edit = edit, setOption = setOption }
end

return eventEdits
