--------------------------------------------------------------------------------------
-- FILE: Localizations.lua   
-- AUTHOR: Michael Peterson -
-- ORIGINAL DATE: 16 August, 2024
--------------------------------------------------------------------------------------
local ADDON_NAME, nsTests = ...
nsTests.Localizations = nsTests.Localizations or {}
local base = nsTests.Base

local L = setmetatable({}, { __index = function(t, k) 
	local v = tostring(k)
	rawset(t, k, v)
	return v
end })

nsTests.Localizations.L = L
local L = nsTests.Localizations.L 
local base = nsTests.Base

-- addonName, gitVersion, localizedVersion, expansionName = base:getAddonInfo()
local  addonName, _, localizedVersion, expansionName = base:getAddonInfo()   

local L = nsTests.Localizations.L
local LOCALE = GetLocale()
if LOCALE == "enUS" then
    L["ADDON_NAME"]       = ADDON_NAME
    L["VERSION"]          = localizedVersion
    L["EXPANSION_NAME"]   = expansionName

    L["ADDON_LOADED_MESSAGE"] = string.format(
        "%s v%s (%s) loaded.",
        L["ADDON_NAME"],
        L["VERSION"],
        L["EXPANSION_NAME"]
    )
end
nsTests.Localizations.loaded = true 
