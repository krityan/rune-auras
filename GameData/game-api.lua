-- Guarded reads from the game's API: the client can change underneath the
-- plugin, so every read of game data goes through here, and one that errors
-- returns nil instead of breaking its caller.

local gameApi = {}

-- `what` labels already logged by Read.
local reported = {}

--- Logs a failed game read, the first time for each `what`.
---@param what string
---@param problem any The error.
local function report(what, problem)
    if reported[what] then
        return
    end

    reported[what] = true
    log("RuneAuras: couldn't read " .. what .. " (the game may have changed): " .. tostring(problem))
end

--- Runs a game read, logging the first failure of each kind (named by
--- `what`), so a read the game broke shows in the console once rather than
--- failing silently or flooding it every frame. Pass a named function, not a
--- closure, so nothing is allocated per call, and have it call native methods
--- with `:`: passing one to pcall itself crashes the client.
---@param what string What's being read, for the log ("a var's value").
---@param fn function Does the read; extra arguments are passed to it.
---@return any value fn's first result; nil if it errored.
---@return boolean ok Whether it ran without error.
function gameApi.Read(what, fn, ...)
    local ok, value = pcall(fn, ...)
    if ok then
        return value, true
    end

    report(what, value)
    return nil, false
end

--- Read without the log, for reads expected to fail sometimes: a name that
--- may not exist, or config before entering the game.
---@param fn function Does the read; extra arguments are passed to it.
---@return any value nil if it errored.
---@return boolean ok
function gameApi.Try(fn, ...)
    local ok, value = pcall(fn, ...)
    if ok then
        return value, true
    end

    return nil, false
end

-- Lookup function to its cache of name to result.
local lookupCaches = {}

--- A lookup by name or id (e.g. gameApi.VarClient, gameApi.ItemConfigName),
--- remembered once found, so something read every frame skips it. A miss
--- isn't remembered: config may not be readable before entering the game.
---@param lookup fun(name: string|integer): any
---@param name string|integer
---@return any found nil if not found (yet).
function gameApi.Cached(lookup, name)
    local cache = lookupCaches[lookup]
    if cache == nil then
        cache = {}
        lookupCaches[lookup] = cache
    end

    local found = cache[name]
    if found == nil then
        found = lookup(name)
        cache[name] = found
    end

    return found
end

local Read, Try = gameApi.Read, gameApi.Try

-- Config and ids by name. Names can be missing (or config unreadable before
-- entering the game), so these are quiet.
local function paramByName(name) return config.Param[name] end
local function struct(name) return config.Struct[name] end
local function enumValues(name) return config.Enum[name].values end
local function structByID(structID) return config.Struct.FromID(structID) end
local function structName(structID) return id.Struct.FromID(structID) end
local function item(itemID) return config.Obj.FromID(itemID) end
local function itemName(itemID) return config.Obj.FromID(itemID).name end
local function itemConfigName(itemID) return id.Obj.FromID(itemID) end
local function soundName(soundID) return id.Sound.FromID(soundID) end
local function componentID(name) return id.Component[name] end
local function sprite(name) return id.Sprite[name] end
local function font(name) return id.Font[name] end
local function cursor(name) return config.Cursor[name].id end
local function varExists(name) return var.VarPlayer[name] ~= nil end
local function varValue(name) return var.VarPlayer[name].value end

--- A param config by name.
---@param name string
---@return userdata? param
function gameApi.Param(name) return (Try(paramByName, name)) end
--- A struct config by name.
---@param name string
---@return userdata? struct
function gameApi.Struct(name) return (Try(struct, name)) end
--- An enum's `{ key, value }` list by name.
---@param name string
---@return table[]? values
function gameApi.EnumValues(name) return (Try(enumValues, name)) end
--- A struct config by id.
---@param structID integer
---@return userdata? struct
function gameApi.StructByID(structID) return (Try(structByID, structID)) end
--- A struct's name by id.
---@param structID integer
---@return string? name
function gameApi.StructName(structID) return (Try(structName, structID)) end
--- An item's config by id.
---@param itemID integer
---@return userdata? item
function gameApi.Item(itemID) return (Try(item, itemID)) end
--- An item's name by id.
---@param itemID integer
---@return string? name
function gameApi.ItemName(itemID) return (Try(itemName, itemID)) end
--- An item's config name by id (TRH17_JASBALL), as opposed to its in-game name.
---@param itemID integer
---@return string? name
function gameApi.ItemConfigName(itemID) return (Try(itemConfigName, itemID)) end
--- A game sound's config name by id (QUEST_BACON_PIG_MACHINE_OPERATE): sounds have no other name.
---@param soundID integer
---@return string? name nil if there's no such sound.
function gameApi.SoundName(soundID) return (Try(soundName, soundID)) end

--- Starts one of the game's sounds playing, not tied to a place in the world,
--- at its bus's volume. The params' `volume` isn't set: the client plays a
--- sound silent below 1 and at full volume from 1 up, so it can't make one
--- quieter, and its default is full.
---@param soundID integer
---@param busName string An audio.AudioBus name ("SFX"): its volume setting in the game's options is how loud the sound plays, except MASTER's, which a sound played into it skips.
local function playSound(soundID, busName)
    local params = audio.SoundPlaybackParams.new()
    params.audioBus = audio.AudioBus[busName]
    local instance = audio.Play(soundID, params)
    if instance ~= nil then
        instance:Start()
    end
end

--- Plays one of the game's sounds now. Logs once if the client refuses.
---@param soundID integer
---@param busName string An audio.AudioBus name ("SFX").
function gameApi.PlaySound(soundID, busName) Read("the game's sound player", playSound, soundID, busName) end

-- The plugin's images. Quiet: a new image only loads after a plugin refresh (prf).
--- Finds a bundled image in its folder.
---@param folder string
---@param name string
---@return userdata? image Nil until the client discovers the resource.
local function resourceImage(folder, name)
    local images = Plugin.resources[folder]
    if images == nil then
        return nil
    end

    return images[name] or images[name .. ".png"]
end

--- One of the plugin's images, resources/<folder>/<name>.png.
---@param folder string
---@param name string
---@return userdata? image
function gameApi.ResourceImage(folder, name) return (Try(resourceImage, folder, name)) end

---@alias ConfigWalkType
---| "Struct" # id.Struct: ids come in rising order
---| "DBRow"  # id.DBRow
---| "Sound"  # id.Sound

-- What each walk is called in the log.
local WALK_LABELS = { Struct = "the list of structs", DBRow = "the list of DB rows", Sound = "the list of sounds" }

--- A walk of every config of one type, from pairs over its id table.
---@class ConfigWalk
---@field what string What's walked, for the log.
---@field iterator any The native iterator, which keeps its place.
---@field state any
---@field control any

local function idPairs(typeName) return pairs(id[typeName]) end
local function nextInWalk(walk) return walk.iterator(walk.state, walk.control) end

--- Starts a walk of every id of a config type that exists. It can be
--- advanced over many Logic ticks.
---@param typeName ConfigWalkType
---@return ConfigWalk? walk nil if pairs can't be used.
function gameApi.ConfigWalk(typeName)
    local what = WALK_LABELS[typeName]
    local ok, iterator, state, control = pcall(idPairs, typeName)
    if not ok then
        report(what, iterator)
        return nil
    end

    return { what = what, iterator = iterator, state = state, control = control }
end

--- The next config in a walk.
---@param walk ConfigWalk
---@return integer? configID nil at the end.
---@return string? name
---@return boolean ok false if reading the next failed: the walk is incomplete.
function gameApi.NextInWalk(walk)
    local ok, configID, name = pcall(nextInWalk, walk)
    if not ok then
        report(walk.what, configID)
        return nil, nil, false
    end

    walk.control = configID
    return configID, name, true
end

local function dbRow(rowID) return config.DBRow.FromID(rowID) end
local function columnValues(row, column) return row:GetColumnValues(column) end

--- A DB row by id.
---@param rowID integer
---@return userdata? row nil if there's none.
function gameApi.DBRow(rowID) return (Try(dbRow, rowID)) end

--- A DB row column's first value.
---@param row userdata
---@param column integer 1-indexed.
---@return any value nil if the column is empty.
function gameApi.ColumnValue(row, column)
    local values = Read("a DB row's column", columnValues, row, column)
    return values and values[1]
end

--- An interface component's combined id by name.
---@param name string
---@return integer? combinedID
function gameApi.ComponentID(name) return (Try(componentID, name)) end
--- A sprite's id by name.
---@param name string
---@return integer? spriteID
function gameApi.Sprite(name) return (Try(sprite, name)) end
--- A font handle by name. id.Font answers even for unknown names (see GameData/Catalogues/font-catalogue).
---@param name string
---@return integer? handle
function gameApi.Font(name) return (Try(font, name)) end
--- A cursor's id by name.
---@param name string
---@return integer? cursorID
function gameApi.Cursor(name) return (Try(cursor, name)) end
--- Whether a VarPlayer exists.
---@param name string
---@return boolean
function gameApi.VarExists(name) return Try(varExists, name) == true end
--- A VarPlayer's value.
---@param name string
---@return any value nil when it doesn't exist or can't be read.
function gameApi.VarPlayer(name) return (Try(varValue, name)) end

local function varPlayerConfig(name) return var.VarPlayer[name] end
--- A VarPlayer's config by name, for vars read often: look it up once and
--- read it with VarValue.
---@param name string
---@return userdata? varConfig nil if there's none.
function gameApi.VarPlayerConfig(name) return (Try(varPlayerConfig, name)) end

local function varClient(name) return var.VarClient[name] end
--- A VarClient's config by name: look it up once and read it with
--- VarValue, so frequent reads skip the name lookup.
---@param name string
---@return userdata? varConfig nil if there's none.
function gameApi.VarClient(name) return (Try(varClient, name)) end

local function configValue(varConfig) return varConfig.value end
--- The current value of a var config (VarClient or VarPlayer).
---@param varConfig userdata
---@return any
function gameApi.VarValue(varConfig) return (Read("a var's value", configValue, varConfig)) end

local function isIntegerVar(varConfig) return varConfig.valueType == ValueType.INTEGER end
--- Whether a var config holds an integer. Reading the value of a var of
--- some other types logs a client error on every read, even guarded, so
--- check before reading a var found by name.
---@param varConfig userdata
---@return boolean
function gameApi.IsIntegerVar(varConfig) return Read("a var's type", isIntegerVar, varConfig) == true end

local function baseVarName(varConfig)
    if not varConfig.isVarBit then
        return nil
    end

    return varConfig.baseVar.configName
end
--- The name of a varbit's base VarPlayer, which VarTransmit names when the
--- varbit changes (never the varbit itself).
---@param varConfig userdata
---@return string? baseName nil for a var that isn't a varbit, or if it can't be read.
---@return boolean ok false if it couldn't be read.
function gameApi.BaseVarName(varConfig) return Read("a varbit's base var", baseVarName, varConfig) end

local function varBitMask(varConfig) return varConfig.varBitMask end
--- A varbit's mask: the bits of its base var's value that hold it.
---@param varConfig userdata A varbit's config.
---@return integer? mask nil if it can't be read.
function gameApi.VarBitMask(varConfig) return math.tointeger((Read("a varbit's mask", varBitMask, varConfig))) end

--- A VarPlayer's value through its cached config, for vars read every frame.
---@param name string
---@return any value nil when it doesn't exist (yet) or can't be read.
function gameApi.CachedVarPlayer(name)
    local varConfig = gameApi.Cached(gameApi.VarPlayerConfig, name)
    return varConfig and gameApi.VarValue(varConfig)
end

-- Members of configs the game handed us. These should always work, so a
-- failure is logged.
local function configName(object) return object.configName end
local function hasParam(object, param) return object:HasParam(param) end
local function paramValue(object, param) return object:GetParamValue(param) end
local function objectID(object) return object.id end
local function displayName(object) return object.name end

--- A config's name.
---@param object userdata
---@return string?
function gameApi.ConfigName(object) return (Read("a config's name", configName, object)) end
--- A config's display name, as the game shows it (an NPC's or item's name).
---@param object userdata
---@return string?
function gameApi.DisplayName(object) return (Read("a config's display name", displayName, object)) end
--- Whether a config has a param.
---@param object userdata A struct or item config.
---@param param userdata A param config.
---@return boolean
function gameApi.HasParam(object, param) return Read("whether a config has a param", hasParam, object, param) == true end
--- A config's value for a param.
---@param object userdata A struct or item config.
---@param param userdata A param config.
---@return any
function gameApi.ParamValue(object, param) return (Read("a config's param", paramValue, object, param)) end
--- A config's id.
---@param object userdata
---@return integer?
function gameApi.ID(object) return (Read("a config's id", objectID, object)) end
--- An item's id from a value that may be the id or the item's config: an
--- OBJ var or param gives the config, VarTransmit the id.
---@param value any
---@return integer? itemID nil for anything else.
function gameApi.ItemID(value)
    if type(value) == "number" then
        return value
    end

    if type(value) ~= "userdata" then
        return nil
    end

    return gameApi.ID(value)
end

local function inventory(invID) return Inventory.Find(invID) end
local function slotItem(inv, index)
    local slot = inv:GetSlot(index)
    return slot and slot.obj
end

--- An inventory by id.
---@param invID integer
---@return userdata? inv nil before the server has sent it.
function gameApi.Inventory(invID) return (Try(inventory, invID)) end
local function itemTotal(inv, itemID) return inv:GetTotal(itemID) end
--- How many of an item an inventory holds, stacks included.
---@param inv userdata
---@param itemID integer
---@return integer? count nil if it can't be read.
function gameApi.ItemTotal(inv, itemID) return (Read("an inventory's item count", itemTotal, inv, itemID)) end
--- The item config in an inventory's slot.
---@param inv userdata
---@param index integer 1-indexed.
---@return userdata? item An empty slot gives an item with id -1.
function gameApi.InventoryItem(inv, index) return (Read("an inventory slot", slotItem, inv, index)) end

local function componentByName(name)
    local combinedID = id.Component[name]
    if combinedID == nil then
        return nil
    end

    return ui.Interfaces:GetComponent(combinedID)
end
local function componentByID(combinedID) return ui.Interfaces:GetComponent(combinedID) end

-- The game area: the interface plugins draw in.
local GAME_AREA = "TOPLEVEL_V2__GAME_AREA"

-- The game area is looked up every frame, so the labels are fixed rather
-- than built from the name.

--- An interface component by name.
---@param name string
---@return userdata? component
function gameApi.Component(name) return (Read("an interface component", componentByName, name)) end
--- An interface component by combined id.
---@param combinedID integer
---@return userdata? component
function gameApi.ComponentByID(combinedID) return (Read("an interface component", componentByID, combinedID)) end

--- The game area component, which plugins draw in.
---@return userdata? area nil before it exists (e.g. at the login screen).
function gameApi.GameArea() return gameApi.Component(GAME_AREA) end

--- The game area's size, e.g. to keep an aura in place on screen as it
--- changes group.
---@return number? width nil if there's no game area.
---@return number? height
function gameApi.GameAreaSize()
    local area = gameApi.GameArea()
    if area == nil then
        return nil
    end

    return area.width, area.height
end

local function textContent(component) return component.content end

--- The text a game interface's text component shows.
---@param component userdata
---@return string? text nil if it can't be read.
function gameApi.TextContent(component) return (Read("an interface text", textContent, component)) end

local function width(component) return component.width end

--- A game interface component's width, in interface units.
---@param component userdata
---@return integer? width nil if it can't be read.
function gameApi.Width(component) return (Read("an interface width", width, component)) end

local function spriteID(component) return component.spriteID end

--- The sprite a game interface's sprite component shows.
---@param component userdata
---@return integer? spriteID -1 when it shows none; nil if it can't be read.
function gameApi.SpriteID(component) return (Read("an interface sprite", spriteID, component)) end

local function tint(component) return component.rgb end

--- The colour a game interface component is tinted with, 0xRRGGBB (0xFFFFFF
--- for none).
---@param component userdata
---@return integer? rgb nil if it can't be read.
function gameApi.Tint(component) return (Read("an interface tint", tint, component)) end

local function isShown(component) return component.visibleGlobal end

--- Whether a game interface component is shown: it and every parent are visible.
---@param component userdata
---@return boolean? shown nil if it can't be read.
function gameApi.IsShown(component) return (Read("an interface component's visibility", isShown, component)) end

local function alpha(component) return component.alpha end

--- A game interface component's opacity.
---@param component userdata
---@return number? alpha 0 (invisible) to 1; nil if it can't be read.
function gameApi.Alpha(component) return (Read("an interface component's opacity", alpha, component)) end

local function spriteRotation(component) return component.rotationDegrees end

--- A game interface sprite's rotation. Its rotationDegrees reads in turns
--- (0 to 1), though setting it takes degrees.
---@param component userdata
---@return number? turns nil if it can't be read.
function gameApi.SpriteRotation(component) return (Read("an interface sprite's rotation", spriteRotation, component)) end

local function associatedObjectID(component) return component.associatedObjectID end

--- The item a game interface's sprite component shows in place of a sprite.
---@param component userdata
---@return integer? itemID -1 when it shows no item; nil if it can't be read.
function gameApi.AssociatedObjectID(component) return (Read("an interface item icon", associatedObjectID, component)) end

local function eachDynamicChild(component, visit) component:IterateDynamicComponents(visit) end

--- Calls `visit` with each of a game interface component's dynamic children
--- (the ones the game's scripts make) until it returns true.
---@param component userdata
---@param visit fun(child: userdata): boolean?
function gameApi.EachDynamicChild(component, visit)
    Read("an interface's dynamic components", eachDynamicChild, component, visit)
end

--- The loaded NPC an NPC var's uid names.
---@param uid integer
---@return userdata? npc nil if there's none.
local function loadedNPC(uid)
    local npc = NPCList.ByUID(uid)[1]
    if npc == nil or not npc.isValid then
        return nil
    end

    return npc
end

local function npcConfigID(uid)
    local npc = loadedNPC(uid)
    return npc and npc.configID
end

--- The config id of an NPC in the world, by the uid NPC vars hold
--- (NPCTARGET's; not the entity's `uid`).
---@param uid integer
---@return integer? configID nil if no such NPC is loaded.
function gameApi.NPCConfigID(uid) return (Read("an NPC", npcConfigID, uid)) end

local function npcName(uid)
    local npc = loadedNPC(uid)
    return npc and npc.displayName
end

--- The name an NPC in the world shows, by the uid NPC vars hold (see NPCConfigID).
---@param uid integer
---@return string? name nil if no such NPC is loaded.
function gameApi.NPCName(uid) return (Read("an NPC's name", npcName, uid)) end

local function isControlDown() return Keyboard.IsControlDown() end
local function isShiftDown() return Keyboard.IsShiftDown() end
--- Whether either Ctrl key is held now. False while the game blocks
--- keyboard data (a restricted text field has focus) or it can't be read.
---@return boolean
function gameApi.IsControlDown() return Read("whether Ctrl is held", isControlDown) == true end
--- Whether either Shift key is held now, as IsControlDown.
---@return boolean
function gameApi.IsShiftDown() return Read("whether Shift is held", isShiftDown) == true end

local function playerAvailable() return Player.IsAvailable() end
local function skillLevel(skill) return Player.GetLevelGameplay(skill) end

--- Whether a player is logged in and readable.
---@return boolean
function gameApi.PlayerAvailable() return Read("whether the player is available", playerAvailable) == true end
--- The player's level in a skill.
---@param skill integer A SkillType value.
---@return integer? level
function gameApi.SkillLevel(skill) return (Read("a skill level", skillLevel, skill)) end

local function baseSkillLevel(skill) return Player.GetLevelCapped(skill) end
--- The player's level in a skill from their XP, without boosts or drains
--- (capped on a free world).
---@param skill integer A SkillType value.
---@return integer? level
function gameApi.BaseSkillLevel(skill) return (Read("a skill's base level", baseSkillLevel, skill)) end

local function mousePosition() return Mouse.GetPosition() end
--- The cursor's position in window pixels, without UI scaling.
---@return userdata? position A Vector2; nil without a mouse (mobile).
function gameApi.MousePosition() return (Read("the mouse position", mousePosition)) end

-- Part of the client's error when an interface runs out of its 4,096
-- dynamic component ids.
local COMPONENT_LIMIT_ERROR = "dynamic ID"

--- Whether an error from creating a UI component is the game's limit on
--- them, rather than a bug.
---@param problem any The error.
---@return boolean
function gameApi.IsComponentLimitError(problem)
    return tostring(problem):find(COMPONENT_LIMIT_ERROR, 1, true) ~= nil
end

local function eventVarName(event) return event.var.configName end
--- The var named in a VarTransmit event.
---@param event table
---@return string? name
function gameApi.EventVarName(event) return (Read("a var update", eventVarName, event)) end

return gameApi
