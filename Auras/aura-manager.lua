-- The aura manager: keeps an on-screen display for every enabled, loaded
-- aura, feeds it values every frame, and works out its conditions, load
-- state, stacking and dynamic group layout. Events and animations it hands
-- to event-detection and aura-animations.

local auraStore = require("Auras/Store/aura-store")
local auraAnimations = require("Auras/aura-animations")
local eventDetection = require("Auras/event-detection")
local conditions = require("Auras/Registries/conditions")
local loadOptions = require("Auras/Registries/load-options")
local dataSources = require("Auras/Registries/data-sources")
local displayTypes = require("Auras/Registries/display-types")
local gameApi = require("GameData/game-api")
local gameClock = require("GameData/Trackers/game-clock")
local textTemplate = require("Auras/Helpers/text-template")

local auraManager = {}

local DISPLAYS = require("Auras/Displays/display-modules")

--- A mounted aura.
---@class MountedEntry
---@field display Placed
---@field displayID DisplayID The type it was made as.
---@field aura Aura
---@field parent userdata The layer it's in.
---@field version integer The store version last applied.
---@field conditionMask integer Which of its conditions passed when it was last applied (see conditions.Mask).
---@field conditionsEveryLogicTick boolean Whether its conditions read a value extrapolated between server ticks.
---@field conditionsTick integer? The server or Logic tick its conditions were last tested on; nil to test next frame.
---@field showsKeybind boolean? Whether its text shows $keybind or $eofKeybind, as its conditions last changed it (see sourceKeybind).
---@field leaving boolean? Unloaded or turned off (it or a group it's in), but kept mounted while its Disappear animation plays (see staysToLeave).
---@field left boolean? Its Disappear animation has ended, so the next sync unmounts it.

--- A mounted dynamic group and its contents, in list order.
---@class DynamicGroupEntry
---@field entry MountedEntry
---@field children MountedEntry[]

--- A source's values this step, kept between steps so reading every
--- source each step allocates nothing.
---@class SourceValue
---@field step integer The step they were read in.
---@field curr number?
---@field max number?
---@field unrounded number?
---@field stacks number?
---@field detailsStep integer? The step the details were read in.
---@field name string?
---@field icon integer?
---@field object integer?
---@field ammo string? The quiver's ammo, for $ammo.
---@field info TextInfo? Its text details (see dataSources.Details): a target source's $target, $level, $hitChance and $weakness.
---@field keybindStep integer? The step the keybind was read in (see sourceKeybind).
---@field keybind TextInfo? The ability's keybinds for $keybind and $eofKeybind, as a TextInfo that's replaced only when one changes.

---@type table<integer, MountedEntry>
local mounted = {}
local gameArea = nil
-- The plugin's full-size layer in the game area, holding the top-level auras.
-- Displays made straight in the game area land behind what's there and
-- don't reliably come to the front, so stacking them by list order (see
-- syncLevel) needs a separate parent, as groups are for their contents.
local container = nil
local gameAreaWidth, gameAreaHeight = nil, nil
local dirty = true
-- Whether the next sync re-applies every aura, not just changed ones.
local applyAll = true
---@type table<integer, boolean> Aura ids the next sync re-applies though their version didn't move: a source they read changed (see Refresh).
local staleIDs = {}
--- What's stacked: a display's root, its overlay (see Placed.overlay) or its
--- unlocked outline (Placed.unlockedOutline).
---@alias StackItem userdata|TextNodes

---@type StackItem[] The display roots, overlays and outlines in the order they were last stacked, so a sync only re-stacks when that order changes.
local stackOrder = {}
---@type table<StackItem, integer> Each root's, overlay's and outline's place in stackOrder.
local stackIndex = {}
---@type table<Display, boolean> Displays whose parts are put back in order next frame (see raiseParts).
local partsToRaise = {}
---@type table<integer|string, Aura[]> Each group's contents as of the last sync (auraStore.ChildrenByGroup).
local childrenOf = {}
-- What childrenIn gives an empty group. Never written to.
local NO_CHILDREN = {}
---@type DynamicGroupEntry[] Found by the last sync. Laid out every frame (see layoutDynamicGroups), as their contents hide and show themselves.
local dynamicGroups = {}
-- Reused each frame for the contents showing in one dynamic group.
local showing = {}
local onAuraMoved = nil
---@type table<string, SourceValue>
local sourceValues = {}
-- Bumped once a Logic tick: sources are read at most once a step, as
-- nothing they read changes faster.
local step = 0
local currentGameArea = gameApi.GameArea
-- The server tick the game area was last looked up on. Leaving the game
-- drops it (Destroy); a rebuild otherwise is caught within a tick.
local gameAreaTick = nil
-- The Logic tick the last step started on; nil starts one every frame.
local stepLogicTick = nil
-- The step the displays were last drawn in (see Draw).
local drawnStep = nil
---@type table<integer, boolean> The auras loaded and shown whatever their load and hide options say, while the editor previews their animations (see ShowForPreview).
local previewShownIDs = {}

--- Destroys a display, quietly. An aura inside a group is a child of the
--- group's layer, so destroying the group has already destroyed it natively;
--- destroying it again may fail.
---@param display Display
local function destroyDisplay(display)
    pcall(display.Destroy, display)
end

--- Destroys a native component, for pcall. Its method is called with `:`
--- here rather than passed to pcall itself, which has crashed the client.
---@param component userdata
local function destroyComponent(component)
    component:Destroy()
end

--- Destroys every display and the container.
local function destroyAll()
    -- The components are already gone if the game area was rebuilt.
    local alive = gameArea ~= nil and currentGameArea() == gameArea
    for _, entry in pairs(mounted) do
        if alive then
            destroyDisplay(entry.display)
        end
    end

    mounted = {}
    stackOrder = {}
    stackIndex = {}
    partsToRaise = {}
    dynamicGroups = {}

    if alive and container ~= nil then
        pcall(destroyComponent, container)
    end

    container = nil
end

--- Makes the container the first time, and keeps it the game area's size.
local function ensureContainer()
    if container == nil then
        container = ui.Layer.new(gameArea)
        -- It covers the whole game area, so it must never catch clicks.
        container.enabled = true
        container.clickthrough = true
        container:SetPos(0, 0)
    end

    container:SetSize(gameArea.width, gameArea.height)
end

local warnedComponentLimit = false
local loggedErrors = {}

--- Reports a display that failed to be made or drawn. Hitting the game's limit
--- of 4,096 interface parts (shared with the main window) is said once; any
--- other error is a bug, logged once per message.
---@param problem any The error.
local function reportDrawFailure(problem)
    problem = tostring(problem)

    if not gameApi.IsComponentLimitError(problem) then
        if not loggedErrors[problem] then
            loggedErrors[problem] = true
            log("[ERROR] RuneAuras: an aura couldn't be drawn: " .. problem)
        end

        return
    end

    if warnedComponentLimit then
        return
    end

    warnedComponentLimit = true
    log("RuneAuras: some auras can't be shown: the game's limit on interface parts was reached. "
        .. "Disabling or deleting auras you don't use makes room.")
end

---@param display Display
---@param aura Aura
local function applyDisplay(display, aura)
    display:Apply(aura)
end

--- Whether an aura's text, or one of its text nodes, shows a field.
---@param aura Aura As its conditions change it.
---@param field TextFieldID
---@return boolean
local function showsField(aura, field)
    if textTemplate.Uses(aura.textTemplate, field) then
        return true
    end

    for _, node in ipairs(aura.texts or {}) do
        if textTemplate.Uses(node.textTemplate, field) then
            return true
        end
    end

    return false
end

--- Whether an aura's text shows a keybind: $keybind or $eofKeybind.
---@param aura Aura
---@return boolean
local function showsKeybind(aura)
    return showsField(aura, "keybind") or showsField(aura, "eofKeybind")
end

--- Whether a display is placed (every type but the groups), so it has
--- events and plays animations.
---@param display Display
---@return boolean
local function isPlaced(display)
    return display.StepAnimation ~= nil
end

--- Applies an aura to its display as its passing conditions change it.
---@param entry MountedEntry
local function applyEntry(entry)
    local aura = conditions.Apply(entry.aura, entry.conditionMask)
    entry.showsKeybind = showsKeybind(aura)
    -- Applying can make parts (texts, ticks), so it can hit the limit.
    local ok, problem = pcall(applyDisplay, entry.display, aura)
    if not ok then
        reportDrawFailure(problem)
    end

    if isPlaced(entry.display) then
        entry.display:SetLingersOnHide(auraAnimations.HasHideAnimation(entry.aura))
    end
end

-- The server and Logic tick this frame is in (see dueTick).
local serverTick = 0
---@type integer?
local logicTick = nil

--- The tick a test of conditions or load options is due on. Game values change
--- once a server tick, but a value extrapolated between them (a `smooth`
--- source: timers) moves every Logic tick. nil, while the Logic tick isn't
--- known, tests every frame.
---@param everyLogicTick boolean Whether the test reads an extrapolated value.
---@return integer?
local function dueTick(everyLogicTick)
    if everyLogicTick then
        return logicTick
    end

    return serverTick
end

--- Whether a source's value is extrapolated between server ticks.
---@param sourceID string
---@return boolean
local function isExtrapolated(sourceID)
    local source = dataSources.Get(sourceID)
    return source ~= nil and source.smooth == true
end

--- Whether one of an aura's source options is ticked.
---@param aura Aura
---@param key string A SourceOptions field.
---@return boolean
local function hasSourceOption(aura, key)
    local options = aura.sourceOptions
    return options ~= nil and options[key] == true
end

--- The source an aura reads: its source, or for "Equipped weapon" the special
--- it stands for (see SourceOptions.rememberSpecial), when there is one.
---@param aura Aura
---@return string? sourceID
local function readSourceID(aura)
    local sourceID = aura.source
    if sourceID ~= dataSources.EQUIPPED_SPECIAL_ID then
        return sourceID
    end

    local remember = hasSourceOption(aura, "rememberSpecial")
    return dataSources.EquippedSpecialID(remember) or sourceID
end

--- Whether an aura on "Equipped weapon" is set to vanish and stands for no
--- special (see SourceOptions.hideWithoutSpecial).
---@param aura Aura
---@return boolean
local function isHiddenWithoutSpecial(aura)
    local isEquipped = aura.source == dataSources.EQUIPPED_SPECIAL_ID
    if not isEquipped or not hasSourceOption(aura, "hideWithoutSpecial") then
        return false
    end

    return readSourceID(aura) == aura.source
end

--- Works out how often an entry's conditions need testing, and has them
--- tested on the next frame, for an entry that's new or whose aura (or the
--- sources) changed.
---@param entry MountedEntry
local function scheduleConditions(entry)
    local aura = entry.aura
    entry.conditionsEveryLogicTick = conditions.NeedEveryLogicTick(aura.conditions, aura.source, isExtrapolated)
    entry.conditionsTick = nil
end

--- Destroys an aura's display, if it has one.
---@param auraID integer
local function unmount(auraID)
    local entry = mounted[auraID]
    if entry == nil then
        return
    end

    destroyDisplay(entry.display)
    mounted[auraID] = nil
end

-- Whether a sync made a display this frame (see restack).
local madeThisFrame = false
---@type integer? The place in stackOrder the next frame restacks from; nil for none.
local restackFrom = nil
-- restack's `from` for every display.
local EVERY_DISPLAY = 1

--- Restacks on the next frame from a place in stackOrder onwards.
---@param from integer
local function requestRestack(from)
    if restackFrom == nil or from < restackFrom then
        restackFrom = from
    end
end

--- Saves an aura's new offset after the player dragged it.
---@param auraID integer
---@param x number
---@param y number
local function onDisplayMoved(auraID, x, y)
    -- Edited (touched) so it's re-applied as well as saved. A dragged aura is
    -- already where it belongs (re-applying leaves it there), but a dragged
    -- group's layer goes back to 0, 0 around its new point.
    local stored = auraStore.Edit(auraID, function(aura) aura.x, aura.y = x, y end)
    if stored == nil then
        return
    end

    -- A group's box around its contents follows them, so resync; and
    -- dragging raised it, so it goes back to its place in the stack.
    dirty = true
    requestRestack(EVERY_DISPLAY)

    if onAuraMoved ~= nil then
        onAuraMoved(auraID)
    end
end

--- Makes an aura's display. Making it can hit the game's limit on interface
--- parts partway; the display then removes what it made, and it's skipped.
---@param aura Aura
---@param parent userdata The layer to make it in.
---@param point GroupPoint? Its group's point; nil at the top level.
local function mount(aura, parent, point)
    local displayModule = DISPLAYS[aura.display]
    if displayModule == nil then
        return
    end

    madeThisFrame = true
    local ok, display = pcall(displayModule.new, parent, aura, point)
    if not ok or display == nil then
        reportDrawFailure(display)
        return
    end

    local auraID = aura.id
    display:SetOnMoved(function(x, y) onDisplayMoved(auraID, x, y) end)
    -- No condition passes yet, so the aura as it's stored decides whether
    -- its text shows $keybind (applyEntry updates it as conditions change).
    mounted[auraID] = { display = display, displayID = aura.display, aura = aura, parent = parent,
        version = auraStore.Version(auraID), conditionMask = 0, showsKeybind = showsKeybind(aura) }
    scheduleConditions(mounted[auraID])
end

--- A group's contents in list order, as of the last sync.
---@param groupID integer? nil for the top level.
---@return Aura[]
local function childrenIn(groupID)
    return childrenOf[groupID or auraStore.TOP_LEVEL] or NO_CHILDREN
end

--- The box around a group's mounted contents, in the group's coordinates;
--- nested groups count their contents. A dynamic group counts only the
--- contents showing: it lays out only those, so a hidden one is left
--- wherever it last was.
---@param group Aura
---@return number? left nil if nothing in it is shown.
---@return number? top
---@return number? right
---@return number? bottom
local function contentBounds(group)
    local onlyShowing = auraStore.IsDynamicGroup(group)
    local left, top, right, bottom
    for _, child in ipairs(childrenIn(group.id)) do
        local entry = mounted[child.id]
        local isCounted = entry ~= nil and entry.display.root ~= nil
            and not (onlyShowing and entry.display.rootHidden)
        if isCounted then
            local childLeft, childTop, childRight, childBottom
            if auraStore.IsGroup(child) then
                childLeft, childTop, childRight, childBottom = entry.display:GetBounds()
            else
                -- Where it rests, so an animation moving it doesn't move the box.
                local root = entry.display.root
                childLeft, childTop = entry.display:Position()
                childRight, childBottom = childLeft + (root.width or 0), childTop + (root.height or 0)
            end

            if childLeft ~= nil then
                left = math.min(left or childLeft, childLeft)
                top = math.min(top or childTop, childTop)
                right = math.max(right or childRight, childRight)
                bottom = math.max(bottom or childBottom, childBottom)
            end
        end
    end

    return left, top, right, bottom
end

-- Aura id to false while its load options (or SourceOptions.hideWithoutSpecial)
-- keep it from loading. updateLoaded works it out each Logic tick.
---@type table<integer, boolean>
local loadedStates = {}
-- The only auras that can be kept from loading: enabled, locked, not in an
-- unlocked dynamic group, with load options or "hide without special".
---@type Aura[]
local loadCandidates = {}
-- Set when the store changes.
local loadCandidatesStale = true

--- Whether an aura is loaded. An unloaded aura isn't mounted, so a dynamic
--- group closes up around it.
---@param aura Aura?
---@return boolean
local function isLoaded(aura)
    return aura ~= nil and loadedStates[aura.id] ~= false
end

--- Re-applies a mounted aura if it changed, its group moved, or everything
--- is being re-applied.
---@param entry MountedEntry
---@param aura Aura
---@param point GroupPoint?
local function updateEntry(entry, aura, point)
    entry.aura = aura
    local version = auraStore.Version(aura.id)
    -- A group makes a new point table when it moves, so this re-places
    -- everything in a group that moved.
    local groupMoved = entry.display.groupPoint ~= point
    if applyAll or staleIDs[aura.id] or entry.version ~= version or groupMoved then
        entry.version = version
        entry.display.groupPoint = point
        scheduleConditions(entry)
        applyEntry(entry)
    end
end

--- Whether an aura that's stopped showing is leaving, or can start to:
--- mounted and showing, with a Disappear animation, or already playing it.
---@param aura Aura
---@return boolean
local function canLeave(aura)
    local entry = mounted[aura.id]
    if entry == nil or entry.left then
        return false
    end

    if entry.leaving then
        return true
    end

    return eventDetection.IsReady() and auraAnimations.HasHideAnimation(aura) and isPlaced(entry.display)
        and entry.display:IsVisible()
end

--- Whether an aura that's stopped showing (unloaded or turned off, or a
--- group it's in was) stays mounted while its Disappear animation plays,
--- marking it as leaving if it's only just stopped. Its display stays
--- where it is meanwhile, so a dynamic group closes up only once it's gone.
---@param aura Aura
---@return boolean
local function staysToLeave(aura)
    if not canLeave(aura) then
        return false
    end

    local entry = mounted[aura.id]
    if not entry.leaving then
        entry.leaving = true
        entry.display:SetLeaving(true)
    end

    return true
end

--- Whether a mounted group that's stopped showing (unloaded or turned off)
--- stays mounted for its contents: while an aura in it, at any depth, can
--- leave (see canLeave). Unmounting the group would destroy them with it.
---@param groupID integer
---@param seen table<integer, boolean>? Groups already looked in, so a damaged save's loop of groups ends.
---@return boolean
local function hasLeavingContents(groupID, seen)
    seen = seen or {}
    seen[groupID] = true

    for _, child in ipairs(childrenIn(groupID)) do
        local isMountedGroup = mounted[child.id] ~= nil and auraStore.IsGroup(child) and not seen[child.id]
        if canLeave(child) or (isMountedGroup and hasLeavingContents(child.id, seen)) then
            return true
        end
    end

    return false
end

--- Keeps an aura that's showing again while it was leaving (see
--- staysToLeave), so its display turns back rather than being remade.
---@param aura Aura
local function comesBack(aura)
    local entry = mounted[aura.id]
    if entry ~= nil and entry.leaving then
        entry.leaving, entry.left = nil, nil
        entry.display:SetLeaving(false)
    end
end

--- Mounts the auras in a group under its layer, placed from the group's
--- point, then each group's contents under its layer. A hidden group's
--- contents aren't drawn. A group that's stopped showing stays while its
--- contents play their Disappear animations (see hasLeavingContents).
---@param groupID integer? nil for the top level.
---@param parent userdata The group's layer (the container at the top level).
---@param point GroupPoint? The group's point.
---@param wanted table<integer, boolean> Collects every aura id mounted.
---@param order StackItem[] Collects the display roots (each followed by its overlay and outline) in list order, for stacking.
---@param dynamic DynamicGroupEntry? Filled with the contents if the group is a dynamic group.
---@param isLeaving boolean? The group has stopped showing, so its contents have too.
local function syncLevel(groupID, parent, point, wanted, order, dynamic, isLeaving)
    for _, aura in ipairs(childrenIn(groupID)) do
        local isShown = not isLeaving and aura.enabled and isLoaded(aura)
        if isShown then
            comesBack(aura)
        end

        local staysForContents = not isShown and auraStore.IsGroup(aura) and mounted[aura.id] ~= nil
            and hasLeavingContents(aura.id)
        if (isShown or staysForContents or staysToLeave(aura)) and not wanted[aura.id] then
            wanted[aura.id] = true
            local entry = mounted[aura.id]
            local needsRemount = entry ~= nil and (entry.displayID ~= aura.display or entry.parent ~= parent)
            if needsRemount then
                unmount(aura.id)
                entry = nil
            end

            if entry == nil then
                mount(aura, parent, point)
            else
                updateEntry(entry, aura, point)
            end

            local mountedEntry = mounted[aura.id]
            if mountedEntry ~= nil and mountedEntry.display.root ~= nil then
                order[#order + 1] = mountedEntry.display.root
                local overlay = mountedEntry.display.overlay
                if overlay ~= nil then
                    order[#order + 1] = overlay
                end

                local outline = mountedEntry.display.unlockedOutline
                if outline ~= nil then
                    order[#order + 1] = outline
                end

                if dynamic ~= nil then
                    mountedEntry.display.layoutManaged = true
                    dynamic.children[#dynamic.children + 1] = mountedEntry
                end

                -- An unlocked dynamic group shows everything in it, so its
                -- whole layout can be seen while it's moved.
                if mountedEntry.display.SetForceShown ~= nil then
                    local inUnlockedGroup = dynamic ~= nil and dynamic.entry.aura.unlocked == true
                    mountedEntry.display:SetForceShown(inUnlockedGroup or previewShownIDs[aura.id] == true)
                end
            end

            if auraStore.IsGroup(aura) and mountedEntry ~= nil then
                local inner = nil
                if auraStore.IsDynamicGroup(aura) then
                    inner = { entry = mountedEntry, children = {} }
                    dynamicGroups[#dynamicGroups + 1] = inner
                end

                syncLevel(aura.id, mountedEntry.display.root, mountedEntry.display.point, wanted, order, inner,
                    not isShown)
                mountedEntry.display:SetBounds(contentBounds(aura))
            end
        end
    end
end

--- Brings each display from a place in stackOrder onwards to the front, so
--- later ones in the list draw over earlier ones (within their parent). A
--- display made this frame ignores MoveToFront, and one shown again loses
--- its place, so they're restacked next frame (`requestRestack`) from there.
---@param from integer A place in stackOrder.
local function restack(from)
    for index = from, #stackOrder do
        stackOrder[index]:MoveToFront()
    end
end

--- Calls `RaiseParts` on the displays that made or showed a part last frame
--- (see restack for why it waits).
local function raiseParts()
    if next(partsToRaise) == nil then
        return
    end

    for display in pairs(partsToRaise) do
        display:RaiseParts()
    end

    partsToRaise = {}
end

--- Whether two stacking orders differ.
---@param first StackItem[]
---@param second StackItem[]
---@return boolean
local function orderDiffers(first, second)
    if #first ~= #second then
        return true
    end

    for index = 1, #first do
        if first[index] ~= second[index] then
            return true
        end
    end

    return false
end

--- Unmounts an aura that's no longer shown or no longer exists, first
--- letting event detection fire its Disappear (see Unmounting).
---@param auraID integer
local function unmountUnwanted(auraID)
    eventDetection.Unmounting(mounted[auraID], auraStore.Get(auraID) ~= nil)
    unmount(auraID)
end

--- Mounts, re-applies and unmounts displays to match the store, and
--- restacks when the order changed (most syncs, an edit to one aura, leave
--- it as it was).
local function sync()
    local wanted, order = {}, {}
    dynamicGroups = {}
    madeThisFrame = false
    childrenOf = auraStore.ChildrenByGroup()
    ensureContainer()
    syncLevel(nil, container, nil, wanted, order)
    applyAll = false

    if next(staleIDs) ~= nil then
        staleIDs = {}
    end

    for auraID in pairs(mounted) do
        if not wanted[auraID] then
            unmountUnwanted(auraID)
        end
    end

    if orderDiffers(order, stackOrder) then
        stackOrder = order
        stackIndex = {}

        for index, root in ipairs(order) do
            stackIndex[root] = index
        end

        restack(EVERY_DISPLAY)
    end

    if madeThisFrame then
        requestRestack(EVERY_DISPLAY)
    end
end

--- When an aura's load options were last tested.
---@class LoadTiming
---@field version integer The store version it was tested at.
---@field tick integer? The server tick it was last tested on.

---@type table<integer, LoadTiming>
local loadTimings = {}

--- Re-applies auras on the next frame after sources or their icons changed
--- (so which values are extrapolated may have too): those reading a source
--- that passes `isAffected`, or every aura.
---@param isAffected (fun(sourceID: string): boolean)? Whether a source changed; nil for all of them.
function auraManager.Refresh(isAffected)
    dirty = true
    loadCandidatesStale = true

    if isAffected == nil then
        applyAll = true
        loadTimings = {}
        return
    end

    for _, aura in ipairs(auraStore.List()) do
        if auraStore.ReadsSource(aura, isAffected) then
            staleIDs[aura.id] = true
            loadTimings[aura.id] = nil
        end
    end
end

--- Syncs on the next frame, re-applying only auras whose store version moved.
function auraManager.RefreshChanged()
    dirty = true
    loadCandidatesStale = true
end

--- The on-screen size of an aura's display. A Text display sizes itself to
--- its text, so its aura's width/height are only nominal.
---@param auraID integer
---@return number? width nil if it isn't mounted.
---@return number? height
function auraManager.DisplaySize(auraID)
    local entry = mounted[auraID]
    if entry == nil or entry.display.width == nil then
        return nil
    end

    return entry.display.width, entry.display.height
end

--- An aura's size on screen, as auraManager.ScreenSize gives it. The UI is
--- handed this (see main.lua) rather than requiring the manager.
---@alias ScreenSizeFunction fun(aura: Aura): number, number

--- An aura's size on screen: its width/height, or for a display that sizes
--- itself (Text), the size it has now.
---@param aura Aura
---@return number width
---@return number height
function auraManager.ScreenSize(aura)
    local displayType = displayTypes.Get(aura.display)
    if displayType ~= nil and displayType.options.sizesItself then
        local width, height = auraManager.DisplaySize(aura.id)
        if width ~= nil then
            return width, height
        end
    end

    return aura.width or 0, aura.height or 0
end

--- Sets what runs after the player drags an aura to a new spot.
---@param callback fun(auraID: integer)
function auraManager.SetOnAuraMoved(callback)
    onAuraMoved = callback
end

--- Redraws the boxes of the groups an aura is in, at every depth, after
--- its box changed outside a sync: the sync works the boxes out before
--- dynamic groups line up their contents, from the contents' old places.
---@param aura Aura
local function refreshEnclosingBounds(aura)
    local groupID = aura.group
    while groupID ~= nil do
        local entry = mounted[groupID]
        if entry == nil or entry.display.root == nil then
            return
        end

        entry.display:SetBounds(contentBounds(entry.aura))
        groupID = entry.aura.group
    end
end

--- Lines up each dynamic group's contents that are showing (not hiding
--- themselves), after the step's values have shown or hidden them, and
--- redraws its box and those of the groups it's in when they moved.
local function layoutDynamicGroups()
    for _, dynamic in ipairs(dynamicGroups) do
        local count = 0
        for _, child in ipairs(dynamic.children) do
            local display = child.display
            if display.root ~= nil and not display.rootHidden then
                count = count + 1
                showing[count] = display
            end
        end

        local group = dynamic.entry.display
        if group.root ~= nil and group:Layout(showing, count) then
            group:SetBounds(contentBounds(dynamic.entry.aura))
            refreshEnclosingBounds(dynamic.entry.aura)
        end
    end
end

local playerAvailable = false
-- sourceValue's choices: also read the source's name and icon, or only its values.
local WITH_DETAILS, VALUES_ONLY = true, false

--- A source's values this step, read once however many auras use it.
---@param sourceID string
---@param withDetails boolean WITH_DETAILS for a source a display shows, or VALUES_ONLY for one only a condition checks.
---@return SourceValue
local function sourceValue(sourceID, withDetails)
    local value = sourceValues[sourceID]
    if value == nil then
        value = {}
        sourceValues[sourceID] = value
    end

    if value.step ~= step then
        value.step = step
        value.curr, value.max, value.unrounded, value.stacks = nil, nil, nil, nil

        if playerAvailable then
            value.curr, value.max, value.unrounded, value.stacks = dataSources.ReadAvailable(sourceID)
        end
    end

    if withDetails and value.detailsStep ~= step then
        value.detailsStep = step
        -- Name and icon don't need a player: an unlocked bar still shows
        -- its icon at the login screen.
        value.name, value.icon, value.object, value.ammo, value.info = dataSources.Details(sourceID)
    end

    return value
end

--- A source's keybinds for $keybind and $eofKeybind, read once a step and
--- only for auras whose text shows one, as reading them reads the action
--- bars. Kept as a TextInfo replaced only when one changes, so a display
--- notices the change without a table made every step.
---@param sourceID string
---@param value SourceValue Its values this step.
---@return TextInfo
local function sourceKeybind(sourceID, value)
    if value.keybindStep ~= step then
        value.keybindStep = step
        local keybind, eofKeybind = dataSources.Keybind(sourceID), dataSources.EofKeybind(sourceID)
        local kept = value.keybind
        if kept == nil or kept.keybind ~= keybind or kept.eofKeybind ~= eofKeybind then
            value.keybind = { keybind = keybind, eofKeybind = eofKeybind }
        end
    end

    return value.keybind
end

--- What a condition's check reads (see ReadCheckValues).
---@param sourceID string
---@return number? curr
---@return number? max
---@return number? stacks
local function readForConditions(sourceID)
    local value = sourceValue(sourceID, VALUES_ONLY)
    return value.curr, value.max, value.stacks
end

--- Whether a check's ability is usable now (see ReadUsable).
---@type ReadUsable
local readUsable = dataSources.Usable

--- Whether an aura loads this step, tested when due (see dueTick) and again
--- whenever the aura changes.
---@param aura Aura Enabled, locked, with load options.
---@return boolean
local function testLoaded(aura)
    local version = auraStore.Version(aura.id)
    local timing = loadTimings[aura.id]
    if timing == nil or timing.version ~= version then
        timing = { version = version }
        loadTimings[aura.id] = timing
    end

    -- Load options read nothing extrapolated, so once a server tick will do.
    local now = dueTick(false)
    if timing.tick == now then
        return loadedStates[aura.id] ~= false
    end

    timing.tick = now
    return loadOptions.Passes(aura)
end

--- Whether an aura is in a dynamic group that's unlocked, which shows
--- everything in it, loaded or not (see Placed.forceShown).
---@param aura Aura
---@return boolean
local function isInUnlockedDynamicGroup(aura)
    local group = aura.group ~= nil and auraStore.Get(aura.group) or nil
    return group ~= nil and auraStore.IsDynamicGroup(group) and group.unlocked == true
end

--- Works out loadCandidates from the store, and lets an aura that's no
--- longer one load (its load options were removed, it or its dynamic group
--- was unlocked, or it's shown for previewing its animations).
local function findLoadCandidates()
    loadCandidatesStale = false
    loadCandidates = {}

    for _, aura in ipairs(auraStore.List()) do
        local hidesWithoutSpecial = aura.source == dataSources.EQUIPPED_SPECIAL_ID
            and hasSourceOption(aura, "hideWithoutSpecial")
        local isPinnedShown = aura.unlocked or previewShownIDs[aura.id] == true or isInUnlockedDynamicGroup(aura)
        local canUnload = aura.enabled and not isPinnedShown and (hidesWithoutSpecial or loadOptions.HasAny(aura))
        if canUnload then
            loadCandidates[#loadCandidates + 1] = aura
        elseif loadedStates[aura.id] == false then
            loadedStates[aura.id] = nil
            dirty = true
        end
    end
end

--- Works out which auras load, resyncing if any changed. Draw calls it once
--- a Logic tick, as nothing it tests moves faster. Only loadCandidates are
--- tested: an unlocked aura (or one in an unlocked dynamic group) always
--- loads, so it can be found and moved, and a disabled one isn't mounted
--- anyway.
local function updateLoaded()
    if loadCandidatesStale then
        findLoadCandidates()
    end

    loadOptions.NewStep()

    for _, aura in ipairs(loadCandidates) do
        local loaded = true
        if isHiddenWithoutSpecial(aura) then
            loaded = false
        elseif loadOptions.HasAny(aura) then
            loaded = testLoaded(aura)
        end

        local wasLoaded = loadedStates[aura.id] ~= false
        if loaded ~= wasLoaded then
            dirty = true
        end

        loadedStates[aura.id] = loaded
    end
end

--- Tests an entry's conditions when they're due, re-applying it when which
--- ones pass changed.
---@param entry MountedEntry
local function updateConditions(entry)
    local auraConditions = entry.aura.conditions
    if auraConditions == nil then
        return
    end

    local now = dueTick(entry.conditionsEveryLogicTick)
    if now ~= nil and entry.conditionsTick == now then
        return
    end

    entry.conditionsTick = now
    local mask = conditions.Mask(auraConditions, readSourceID(entry.aura), readForConditions, readUsable)
    if mask ~= entry.conditionMask then
        entry.conditionMask = mask
        applyEntry(entry)
    end
end

--- Fires the events a draw brought about, then moves the display's
--- animation on. A leaving aura whose Disappear animation has ended is
--- unmounted by the next sync.
---@param entry MountedEntry
---@param sourceID string?
---@param curr number?
---@param unrounded number? A smooth source's curr before rounding.
local function updateEvents(entry, sourceID, curr, unrounded)
    eventDetection.Update(entry, sourceID, curr, playerAvailable)
    auraAnimations.Update(entry.aura, entry.display, sourceID, unrounded or curr)

    local display = entry.display
    display:StepAnimation(logicTick)

    if entry.leaving and not display:IsPlaying("hide") then
        entry.left = true
        dirty = true
    end
end

--- Feeds a display its source's values this step. Drawing a value can make
--- parts (a bar's ticks), so it's guarded against the limit on them.
---@param entry MountedEntry
local function drawEntry(entry)
    local sourceID = readSourceID(entry.aura)
    local curr, max, unrounded, stacks = nil, nil, nil, nil
    local name, icon, object, ammo, info = nil, nil, nil, nil, nil
    if sourceID ~= nil then
        local value = sourceValue(sourceID, WITH_DETAILS)
        curr, max, unrounded, stacks = value.curr, value.max, value.unrounded, value.stacks
        name, icon, object, ammo, info = value.name, value.icon, value.object, value.ammo, value.info

        -- An ability has no other text details, so its keybind takes their place.
        if entry.showsKeybind and info == nil then
            info = sourceKeybind(sourceID, value)
        end
    end

    updateConditions(entry)
    -- A smooth source's unrounded value is only for drawing; text keeps the
    -- rounded one. Each display decides whether to use it.
    local display = entry.display
    if display.SetDetails ~= nil then
        local ok, problem = pcall(display.SetDetails, display, name, icon, object, ammo, info)
        if not ok then
            reportDrawFailure(problem)
        end
    end

    local ok, problem = pcall(display.SetValue, display, curr, max, unrounded, stacks)
    if not ok then
        reportDrawFailure(problem)
    end

    if entry.aura.showQueued == true and display.SetQueueEffect ~= nil then
        local alpha, rotation = dataSources.QueueEffect(sourceID)
        ok, problem = pcall(display.SetQueueEffect, display, alpha, rotation)

        if not ok then
            reportDrawFailure(problem)
        end
    end

    if isPlaced(display) then
        updateEvents(entry, sourceID, curr, unrounded)
    end

    if display.needsRestack then
        display.needsRestack = nil
        requestRestack(stackIndex[display.root])
    end

    if display.partsMade then
        partsToRaise[display] = true
    end
end

--- Keeps the displays in step with the game area's size: anchored positions
--- depend on it. Old saves' group positions convert once it's known. Draw
--- checks once a Logic tick (a resize shows within 20 ms), not every frame.
local function followGameAreaSize()
    if gameArea.width == gameAreaWidth and gameArea.height == gameAreaHeight then
        return
    end

    gameAreaWidth, gameAreaHeight = gameArea.width, gameArea.height
    dirty = true
    applyAll = true
    auraStore.MigratePositions(gameAreaWidth, gameAreaHeight)
end

--- Draws every aura. Call every frame.
function auraManager.Draw()
    auraStore.SavePending()
    serverTick = gameClock.ServerTicks()

    if gameArea == nil or gameAreaTick ~= serverTick then
        gameAreaTick = serverTick
        local area = currentGameArea()
        if area ~= gameArea then
            destroyAll()
            gameArea = area
            dirty = true
        end
    end

    if gameArea == nil then
        return
    end

    -- Shared state is looked up once a step, and auras sharing a data
    -- source (or checking it in a condition) read it once.
    logicTick = gameClock.LogicTick()

    if logicTick == nil or logicTick ~= stepLogicTick then
        stepLogicTick = logicTick
        step = step + 1
        followGameAreaSize()
        playerAvailable = gameApi.PlayerAvailable()
        updateLoaded()
    end

    -- Before the sync, which may destroy a display waiting for it.
    raiseParts()
    local synced = dirty

    if dirty then
        dirty = false
        sync()
    elseif restackFrom ~= nil then
        local from = restackFrom
        restackFrom = nil
        restack(from)
    end

    -- A display only changes when the step's values do, or a sync mounted or
    -- re-applied it, so other frames would repeat the last draw.
    if synced or drawnStep ~= step then
        drawnStep = step

        for _, entry in pairs(mounted) do
            drawEntry(entry)
        end

        layoutDynamicGroups()
        eventDetection.EndStep(playerAvailable)
    end
end

--- Keeps auras loaded and shown whatever their load and hide options say,
--- without unlocking them, while the editor previews their animations;
--- those shown before go back to their options. One still isn't drawn
--- while it's turned off or its group isn't loaded.
---@param auraIDs integer[]? nil for none.
function auraManager.ShowForPreview(auraIDs)
    local shown = {}
    for _, auraID in ipairs(auraIDs or {}) do
        shown[auraID] = true
    end

    -- Showing or letting go of an aura here isn't it appearing or
    -- disappearing in play, so it plays no animation or sound.
    local changed = false
    for auraID in pairs(previewShownIDs) do
        if not shown[auraID] then
            eventDetection.AdoptNextVisibility(auraID)
            changed = true
        end
    end

    for auraID in pairs(shown) do
        if not previewShownIDs[auraID] then
            eventDetection.AdoptNextVisibility(auraID)
            changed = true
        end
    end

    if not changed then
        return
    end

    previewShownIDs = shown
    loadCandidatesStale = true
    dirty = true
end

--- Plays an aura's animation for an event on its display now, so it can
--- be seen while it's set up (see ShowForPreview for keeping it shown). A
--- Disappear animation ends with the display shown again. Does nothing if
--- the aura isn't drawn or has no animation for the event.
---@param auraID integer
---@param eventID AuraEventID
function auraManager.PreviewAnimation(auraID, eventID)
    local entry = mounted[auraID]
    if entry ~= nil and isPlaced(entry.display) then
        auraAnimations.Preview(entry.aura, eventID, entry.display)
    end
end

--- Destroys every display; the next Draw makes them again.
function auraManager.Destroy()
    destroyAll()
    gameArea = nil
    dirty = true
    loadCandidatesStale = true
end

return auraManager
