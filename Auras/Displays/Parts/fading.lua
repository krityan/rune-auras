-- Fading a display's parts. A layer's alpha doesn't fade what's in it, so
-- the alpha of each part in a layer (and in the layers inside it) is scaled
-- from what it was before fading began.

local fading = {}

--- What a fade has done to a layer's parts, so they can be put back. Parts
--- are keyed by their ids (see partKey), not by the component: a walk of a
--- layer hands over a new component object for the same part each time.
---@class FadeState
---@field bases table<integer, number> Each part's alpha before the fade.
---@field written table<integer, number> The alpha the fade last gave each part, as read back.

-- Alphas closer than this are the same: the client stores alpha in a colour's alpha byte.
local SAME_ALPHA = 0.01
-- How many dynamic ids a category has: an interface's are 0 to 4,096.
local DYNAMIC_IDS = 4097

---@type FadeState? The fade the visitor is applying.
local visiting = nil
-- The opacity the visitor scales each part's alpha by.
local visitingAlpha = 1

--- A number naming a part. A dynamic id is unique among the interface's
--- live components of its category, so the pair names it alone, and as a
--- whole number the key makes no garbage, walked 50 times a second.
---@param component userdata
---@return integer
local function partKey(component)
    return component.categoryID * DYNAMIC_IDS + component.dynamicID
end

--- Fades one part, or every part in a layer. A part whose alpha isn't what
--- the fade last gave it was changed by its display since, so that becomes
--- its alpha to fade from. Shared by every walk, so fading makes no closures.
---@param component userdata
---@return boolean stop Always false, so the walk goes on.
local function visit(component)
    if component.type == ui.ComponentType.LAYER then
        component:IterateDynamicComponents(visit)
        return false
    end

    local state = visiting
    local key = partKey(component)
    local current = component.alpha
    local written = state.written[key]
    if written == nil or math.abs(current - written) > SAME_ALPHA then
        state.bases[key] = current
    end

    component.alpha = state.bases[key] * visitingAlpha
    state.written[key] = component.alpha
    return false
end

--- A new fade for a layer.
---@return FadeState
function fading.NewState()
    return { bases = {}, written = {} }
end

--- Fades every part in a layer to `alpha` of the alpha it had, including
--- parts made since the fade began. At 1 the parts get their alpha back and
--- the fade forgets them.
---@param layer userdata?
---@param state FadeState
---@param alpha number 0 (invisible) to 1.
function fading.Apply(layer, state, alpha)
    if layer == nil then
        return
    end

    visiting, visitingAlpha = state, alpha
    layer:IterateDynamicComponents(visit)
    visiting = nil

    if alpha >= 1 then
        state.bases, state.written = {}, {}
    end
end

return fading
