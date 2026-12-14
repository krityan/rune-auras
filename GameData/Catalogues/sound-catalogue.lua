-- The game's sounds, by name, for searching: walked from the client's list
-- of sound names in the background the first time they're needed, so the
-- list is never out of date. Sounds have only config names, shown as words.

local gameApi = require("GameData/game-api")

local soundCatalogue = {}

local EVENT_ID = "runeAuras_soundCatalogue"
-- Sound names walked each Logic tick.
local SOUNDS_PER_TICK = 1000

--- A game sound as the search lists it.
---@class GameSound
---@field id integer
---@field label string Its config name as words ("Quest bacon pig machine operate").

---@type GameSound[] Every sound walked so far: in the order walked, then by label once the walk is done.
local sounds = {}
---@type string[] Each sound's label in lower case, by its place in `sounds`, for searching and sorting.
local searchTexts = {}
-- Between a sort key's label and its place: it sorts below the space, so a
-- label sorts before longer ones it begins ("cannon" before "cannon fire").
local SORT_SEPARATOR = "\1"
local SORT_PLACE_PATTERN = SORT_SEPARATOR .. "(%d+)$"
---@type ConfigWalk? The walk in progress; nil before it starts and once it's done.
local walk = nil
local isLoaded = false

--- A sound's config name as words: lower case with a capital first letter,
--- underscores as spaces, and none leading ("_6AWE1_SARADOMIN" is "6awe1
--- saradomin").
---@param name string
---@return string
function soundCatalogue.LabelFor(name)
    local words = name:gsub("^_+", ""):gsub("_+", " "):lower()
    return words:sub(1, 1):upper() .. words:sub(2)
end

--- Stops a walk in progress.
function soundCatalogue.Stop()
    if walk ~= nil then
        walk = nil
        Event.Logic.Unsubscribe(EVENT_ID)
    end
end

--- Puts the sounds in order by label (case ignored), so a search lists
--- them alphabetically. Sorted as plain strings, each label followed by its
--- place (which keeps equal labels apart), as sorting plain strings is much
--- faster than calling a Lua comparer for each pair of so many sounds. It
--- runs once, as the walk ends.
local function sortByLabel()
    local keys = {}
    for index, searchText in ipairs(searchTexts) do
        keys[index] = searchText .. SORT_SEPARATOR .. index
    end

    table.sort(keys)
    local sortedSounds, sortedTexts = {}, {}
    for position, key in ipairs(keys) do
        local index = tonumber(key:match(SORT_PLACE_PATTERN))
        sortedSounds[position], sortedTexts[position] = sounds[index], searchTexts[index]
    end

    sounds, searchTexts = sortedSounds, sortedTexts
end

--- Walks a batch of sound names, finishing the walk at its end or when the
--- client refuses one (keeping what was walked, sorted). The game has tens
--- of thousands, too many to walk in one go without a stall.
local function walkBatch()
    for _ = 1, SOUNDS_PER_TICK do
        local soundID, name, ok = gameApi.NextInWalk(walk)
        if not ok or soundID == nil then
            soundCatalogue.Stop()
            sortByLabel()
            isLoaded = true
            return
        end

        if type(name) == "string" and name ~= "" then
            local label = soundCatalogue.LabelFor(name)
            sounds[#sounds + 1] = { id = soundID, label = label }
            searchTexts[#sounds] = label:lower()
        end
    end
end

--- Starts walking the sound names in the background, if that hasn't
--- started yet. Search finds what's walked so far meanwhile, unsorted.
function soundCatalogue.Load()
    if isLoaded or walk ~= nil then
        return
    end

    walk = gameApi.ConfigWalk("Sound")

    if walk == nil then
        isLoaded = true
        return
    end

    Event.Logic.Subscribe(EVENT_ID, walkBatch)
end

--- Whether every sound name has been walked.
---@return boolean
function soundCatalogue.IsLoaded()
    return isLoaded
end

--- A sound's label, whether or not the walk has reached it.
---@param soundID integer
---@return string
function soundCatalogue.Label(soundID)
    local name = gameApi.SoundName(soundID)
    if type(name) ~= "string" or name == "" then
        return "Sound " .. soundID
    end

    return soundCatalogue.LabelFor(name)
end

--- Whether one found sound lists before another: by label, case ignored.
---@param first GameSound
---@param second GameSound
---@return boolean
local function isBefore(first, second)
    return first.label:lower() < second.label:lower()
end

--- The sounds whose label holds some text (case ignored), alphabetically,
--- up to a limit: the search stops there, so a short text over every sound
--- stays quick. Before the walk is done, it finds among those walked so far.
---@param text string "" for the first sounds.
---@param limit integer
---@return GameSound[]
function soundCatalogue.Search(text, limit)
    local wanted = text:lower()
    local found = {}
    for index, searchText in ipairs(searchTexts) do
        if wanted == "" or searchText:find(wanted, 1, true) ~= nil then
            found[#found + 1] = sounds[index]

            if #found >= limit then
                break
            end
        end
    end

    -- The whole list is in order only once the walk is done.
    if not isLoaded then
        table.sort(found, isBefore)
    end

    return found
end

return soundCatalogue
