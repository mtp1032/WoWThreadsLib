--=================================================================================
-- Filename: Locales.lua
-- Author: Michael Peterson
-- Date: October, 2026
--=================================================================================
local ADDON_NAME, nswt = ...

nswt.Locales = nswt.Locales or {}
nswt.Core = nswt.Core or {}
local core = nswt.Core

-- =====================================================================
--                      LOCALIZATION
-- =====================================================================
local Lt = setmetatable({}, { __index = function(t, k) 
	local v = tostring(k)
	rawset(t, k, v)
	return v
end })
nswt.Locales.Lt = Lt
local Lt = nswt.Locales.Lt

-- libName, gitVersion, localizedVersion, expansionName
local libName, _, localizedVersion, expansionName = core:getLibInfo()
-- print( libName .. ", " .. localizedVersion .. ", " .. expansionName )
local LOCALE = GetLocale()
if LOCALE == "enUS" then
    Lt["VERSION"]          = localizedVersion
    Lt["EXPANSION_NAME"]   = expansionName
    Lt["ADDON_LOADED_MSG"] = string.format( "(%s loaded %s v%s, (%s)", ADDON_NAME, libName, Lt["VERSION"], Lt["EXPANSION_NAME"] )
	
    -- Thread Errors                          Thread-specific messages
	Lt["TH_PARAM_INVALID_TYPE"]		= "Uknown or unexpected data type. "
    Lt["TH_PARAM_NIL"]  		        = "Function Parameter nil. "
    Lt["TH_INVALID_THREAD_CONTEXT"]  = "Caller not a thread but the game client, WoW.exe. "
	Lt["TH_HANDLE_NIL"] 		        = "Thread handle was nil. "
	Lt["TH_COROUTINE_NIL"]           = "Thread's coroutine is nil. "
	Lt["TH_HANDLE_MALFORMED"]	    = "Malformed thread handle."
    Lt["TH_HANDLE_INVALID"]          = "Thread handle invalid."
    Lt["TH_NOT_COMPLETED"]           = "Thread has not yet completed. "
    Lt["TH_NOT_FOUND"]               = "Thread handle not found. "
    Lt["TH_LIB_NOT_FOUND"]           = "WoW Threads Library not found. "
    Lt["TH_STATE_IS_DEAD"]           = "It's dead, Jim. "
    Lt["TH_IS_SLEEPING"]             = "Thread sleeping and cannot proceed."
    Lt["TH_NOT_SLEEPING"]            = "Thread is sleeping and cannot be signaled. "
    Lt["TH_EXIT_NORMAL"]             = "Thread completed normally. "
    Lt["TH_EXIT_ERROR"]              = "Thread completed with error. "
    -- Signal failures
	Lt["SIGNAL_OUT_OF_RANGE"]	    = "Signal is out of range. "
    Lt["SIGNAL_UKNOWN"]              = "Signal does not match WoWThread's signals."
    Lt["SIGNAL_IS_NIL"]	            = "Signal is nil. "
    Lt["SIG_NONE_PENDING"]           = "SIG_NONE_PENDING can not be used. "
end
nswt.Locales.loaded = true