-- Picking one of the game's sounds: a typeahead searching their names (see
-- sound-catalogue), with None first, as the item picker is for items.

local soundCatalogue = require("GameData/Catalogues/sound-catalogue")
local fastTypeahead = require("UI/PrettyUI/fast-typeahead")

local soundPicker = {}

-- Combo entry id and typeahead order for None; sounds' ids start at 1.
local NONE_ID, NONE_ORDER = 0, 0
-- The most sounds a search lists.
local MAX_RESULTS = 200

---@class SoundPickerOptions
---@field soundID integer? The sound picked now; nil for none.
---@field onPick fun(soundID: integer?) Called when a different sound (or None, nil) is picked.

--- Adds the typeahead to a view, and starts the game's sound names
--- loading if they haven't, which takes about a second: a search meanwhile
--- finds those loaded so far.
---@param view EditorView
---@param options SoundPickerOptions
function soundPicker.Add(view, options)
    soundCatalogue.Load()
    local pickedID = options.soundID
    local selectedID = pickedID or NONE_ID
    local pickedLabel = pickedID and soundCatalogue.Label(pickedID)

    --- The typeahead's entries for a typed text: None, the sound picked
    --- (so it stays selected), then the search's finds, up to MAX_RESULTS:
    --- PrettyUI filters every entry the typeahead holds on each keystroke,
    --- so the game's tens of thousands of sounds would make typing hitch.
    --- New tables each time, as the combo box changes its entries.
    ---@param text string
    ---@return table[]
    local function entriesFor(text)
        local entries = { { label = "None", id = NONE_ID, order = NONE_ORDER } }
        if pickedID ~= nil then
            entries[2] = { label = pickedLabel, id = pickedID, order = NONE_ORDER + 1 }
        end

        for index, sound in ipairs(soundCatalogue.Search(text, MAX_RESULTS)) do
            if sound.id ~= pickedID then
                entries[#entries + 1] = { label = sound.label, id = sound.id, order = NONE_ORDER + 1 + index }
            end
        end

        return entries
    end

    local shown = { label = pickedLabel or "None", id = selectedID, order = NONE_ORDER }

    -- No label: the tab and the section's title already say what it picks.
    fastTypeahead.AddSearched(view, {
        entries = { shown },
        selectedID = selectedID,
        tooltip = "Type part of its name",
        onChange = function(_, entryID, _, eventType)
            if eventType ~= ui.SelectionChangeEvent.SELECTED or entryID == selectedID then
                return
            end

            if entryID == NONE_ID then
                options.onPick(nil)
            else
                options.onPick(entryID)
            end
        end,
    }, entriesFor)
end

return soundPicker
