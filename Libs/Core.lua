---------------------------------------------------------
-- Filename: Core.lua
-- Author: Michael Peterson
-- Date: October, 2026

local ADDON_NAME, nswt = ...  -- name space wow threads

nswt.Core = nswt.Core or {}
local core = nswt.Core

local MAJOR = 0
local MINOR = 9
local PATCH = 8
local gitVersion = MAJOR * 10000 + MINOR * 100 + PATCH
local localizedVersion = string.format("%d.%d.%d", MAJOR, MINOR, PATCH)  
-----------------------------------------------------------------
-- Private functions
-----------------------------------------------------------------
local function getExpansionName()
    -- Check for Forever / Classic level explicitly if desired, 
    -- or let it resolve through the dynamic lookup table.
    local expansionLevel = GetExpansionLevel()
    
    if expansionLevel == 0 then
        -- Custom override or localized string for Forever
        return "Wow: Forever"
    end

    -- Dynamically fetch localized expansion name from global strings 
    -- e.g., EXPANSION_NAME0, EXPANSION_NAME1, etc.
    local globalName = _G["EXPANSION_NAME" .. expansionLevel]
    if globalName then
        return globalName
    end

    -- Fallback chain
    local fallbackName = select(4, GetBuildInfo())
    return fallbackName
end


-- libName, gitVersion, localizedVersion, expansionName = core:getLibnfo()
function core:getLibInfo()
    local libName = "WoWThreadsLib"
    local expansionName = getExpansionName()
    return libName, gitVersion, localizedVersion, expansionName
end

nswt.Core.loaded = true

