-- Ability key presses: presses of keys the action bar slots are bound to,
-- counted per icon a slot shows, outside chat. Uses are ability-uses'.

local actionBar = require("GameData/Trackers/action-bar")
local gameApi = require("GameData/game-api")
local keybindLabels = require("GameData/Catalogues/keybind-labels")

local abilityPresses = {}

local EVENT_ID = "runeAuras_abilityPresses"
--- A chat box's input line and the var holding what's typed in it.
---@class ChatInput
---@field line string The input line's component name.
---@field typed string The VarClient holding what's typed.
---@field isMain boolean? The main box, which counts even when not shown; a split box counts only while shown.

---@type ChatInput[]
local CHAT_INPUTS = {
    { line = "CHATDEFAULT__INPUT", typed = "CHATINPUT", isMain = true },
    { line = "CHATDEFAULT2__INPUT", typed = "CHATINPUT2" },
    { line = "CHATDEFAULT3__INPUT", typed = "CHATINPUT3" },
    { line = "CHATDEFAULT4__INPUT", typed = "CHATINPUT4" },
    { line = "CHATDEFAULT5__INPUT", typed = "CHATINPUT5" },
    { line = "CHATDEFAULT6__INPUT", typed = "CHATINPUT6" },
    { line = "CHATDEFAULT8__INPUT", typed = "CHATINPUT8" },
}

---@type table<integer, integer> Sprite id to how many times a slot showing it has been pressed this session.
local counts = {}

--- A game component by name.
---@param name string
---@return userdata?
local function component(name)
    local combinedID = gameApi.Cached(gameApi.ComponentID, name)
    return combinedID and gameApi.ComponentByID(combinedID)
end

--- What's typed in a chat box's input line.
---@param varName string
---@return string typed "" with nothing typed, or when it can't be read.
local function typedText(varName)
    local config = gameApi.Cached(gameApi.VarClient, varName)
    local value = config and gameApi.VarValue(config)
    return type(value) == "string" and value or ""
end

--- Whether a chat box's input line is taking typing. While it isn't, it
--- shows a bracketed prompt ("[Public Chat - Press Enter to Chat]") with
--- nothing typed; opened, it shows what's typed, if anything. Key events
--- arrive once the game has handled the key, so the key that opened it, or
--- was typed into it, already shows.
---@param chatInput ChatInput
---@return boolean
local function isTakingTyping(chatInput)
    local line = component(chatInput.line)
    if line == nil or not (chatInput.isMain or gameApi.IsShown(line)) then
        return false
    end

    local text = gameApi.TextContent(line)
    if text == nil then
        return false
    end

    local showsPrompt = typedText(chatInput.typed) == "" and text:sub(1, 1) == "[" and text:sub(-1) == "]"
    return not showsPrompt
end

--- Whether the player is typing in a chat box.
---@return boolean
local function isTypingInChat()
    for _, chatInput in ipairs(CHAT_INPUTS) do
        if isTakingTyping(chatInput) then
            return true
        end
    end

    return false
end

--- A key event's fields. The payload is the client's, so it's read guarded.
---@param event userdata
---@return boolean isRepeat
---@return integer gameKey
---@return integer modifiers
local function readKeyEvent(event)
    return event.isRepeat, event.gameKey, event.modifiers
end

--- Counts a press of the slots bound to a key, unless it went to chat. A
--- press counts whether or not the game uses the ability (on the global
--- cooldown, nothing to hit), and a held key repeating doesn't count again.
---@param event userdata A KeyDown event.
local function onKeyDown(event)
    local ok, isRepeat, gameKey, modifiers = pcall(readKeyEvent, event)
    if not ok or isRepeat or gameKey == nil then
        return
    end

    local label = keybindLabels.ForPress(gameKey, modifiers or 0)
    if label == nil then
        return
    end

    local pressed = {}
    actionBar.EachSpriteBoundTo(label, function(sprite) pressed[#pressed + 1] = sprite end)

    if #pressed == 0 or isTypingInChat() then
        return
    end

    for _, sprite in ipairs(pressed) do
        counts[sprite] = (counts[sprite] or 0) + 1
    end
end

--- How many times slots showing an ability have been pressed this session;
--- it goes up by one with each press of each slot.
---@param sprites integer[] The ability's icons (see actionBar.IsUsable).
---@return integer
function abilityPresses.Count(sprites)
    local total = 0
    for _, sprite in ipairs(sprites) do
        total = total + (counts[sprite] or 0)
    end

    return total
end

--- Forgets every press, on leaving the game.
function abilityPresses.Reset()
    counts = {}
end

--- Starts following key presses. Call once, at load.
function abilityPresses.Start()
    Event.KeyDown.Subscribe(EVENT_ID, onKeyDown)
end

--- Stops following key presses.
function abilityPresses.Stop()
    Event.KeyDown.Unsubscribe(EVENT_ID)
end

return abilityPresses
