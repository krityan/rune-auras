-- Keybind labels: a key press written as the action bars write a slot's
-- keybind ("1", "Q", "F1", "c-Q" for Ctrl+Q), so a press can be matched to
-- the slots it uses. Built once from the client's key names.

local keybindLabels = {}

-- Each key's GameKey name and the label the bars show for it. The enum
-- can't be walked, so its values are looked up by these names. Numpad
-- digits arrive as the plain digit keys, as the game treats them.
local KEY_LABELS = {
    { name = "_0", label = "0" }, { name = "_1", label = "1" }, { name = "_2", label = "2" },
    { name = "_3", label = "3" }, { name = "_4", label = "4" }, { name = "_5", label = "5" },
    { name = "_6", label = "6" }, { name = "_7", label = "7" }, { name = "_8", label = "8" },
    { name = "_9", label = "9" },
    { name = "MINUS", label = "-" }, { name = "EQUALS", label = "=" },
    { name = "LEFT_BRACKET", label = "[" }, { name = "RIGHT_BRACKET", label = "]" },
    { name = "SEMICOLON", label = ";" }, { name = "APOSTROPHE", label = "'" }, { name = "HASH", label = "#" },
    { name = "COMMA", label = "," }, { name = "FULLSTOP", label = "." }, { name = "SLASH", label = "/" },
    { name = "BACKSLASH", label = "\\" },
    { name = "NUMPAD_ADD", label = "+" }, { name = "NUMPAD_SUBTRACT", label = "-" },
    { name = "NUMPAD_MULTIPLY", label = "*" }, { name = "NUMPAD_DIVIDE", label = "/" },
}
for letter = string.byte("A"), string.byte("Z") do
    local name = string.char(letter)
    KEY_LABELS[#KEY_LABELS + 1] = { name = name, label = name }
end

for number = 1, 12 do
    KEY_LABELS[#KEY_LABELS + 1] = { name = "F" .. number, label = "F" .. number }
end

-- Each modifier's ModifierKey name and the prefix the bars write for it.
local MODIFIER_PREFIXES = {
    { name = "SHIFT", prefix = "s-" },
    { name = "CONTROL", prefix = "c-" },
    { name = "ALT", prefix = "a-" },
}

---@type table<integer, string>? GameKey value to its label; built on first use, as the enums are the client's.
local labelsByKey = nil
---@type table<integer, string>? A single modifier's bit to its prefix.
local prefixesByBit = nil
-- Every modifier bit a label can have.
local modifierBits = 0

--- Builds the lookups from the client's enums.
local function build()
    labelsByKey, prefixesByBit = {}, {}

    for _, key in ipairs(KEY_LABELS) do
        local value = GameKey[key.name]
        if value ~= nil then
            labelsByKey[value] = key.label
        end
    end

    for _, modifier in ipairs(MODIFIER_PREFIXES) do
        local bit = ModifierKey[modifier.name]
        if bit ~= nil then
            prefixesByBit[bit] = modifier.prefix
            modifierBits = modifierBits | bit
        end
    end
end

--- A key press as the action bars write a keybind. With two modifiers held
--- it's nil: a slot's keybind has at most one.
---@param gameKey integer A GameKey value.
---@param modifiers integer ModifierKey bits held (Meta is ignored).
---@return string? label nil for a key the bars don't show.
function keybindLabels.ForPress(gameKey, modifiers)
    if labelsByKey == nil then
        build()
    end

    local label = labelsByKey[gameKey]
    if label == nil then
        return nil
    end

    local held = modifiers & modifierBits
    if held == 0 then
        return label
    end

    local prefix = prefixesByBit[held]
    return prefix and prefix .. label
end

return keybindLabels
