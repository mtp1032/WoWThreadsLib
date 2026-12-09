--=================================================================================
-- Filename: SuiteThreadContext.lua
-- Author: Michael Peterson
-- Date: October, 2026
--=================================================================================
local ADDON_NAME, nsTests = ...

nsTests.SuiteThreadContext    = nsTests.SuiteThreadContext or {}

-- if not ns.CollectResults.loaded then
--     print( "CollectResults.lua not loaded!")
--     return
-- end

local L     = nswt.Locales.L
local core  = nswt.Core

local _, localizedVersion = core:getLibInfo()
local thread = LibStub("WoWThreadsLib", localizedVersion )
if not thread then
    error( L["THREAD_LIB_NOT_FOUND"] )
end
 
local SIG_READY           = thread.SIG_READY
local SIG_START           = thread.SIG_START
local SIG_STOP            = thread.SIG_STOP
local SIG_TASK_COMPLETE   = thread.SIG_TASK_COMPLETE
local SIG_ALERT           = thread.SIG_ALERT
local SIG_CONDITION_MET   = thread.SIG_CONDITION_MET
local SIG_TERMINATE       = thread.SIG_TERMINATE
local SIG_NONE_PENDING    = thread.SIG_NONE_PENDING

local main_h = nil
local testOne_h = nil

local function testOne(... )
    local DONE = false

    while not DONE do
        thread:yield()

        local signal, sender_h, handleName = thread:getSignal()
        assert( signal, "Assert Failed")


        print( tostring(signal))
        print( tostring( sender_h))
        print( handleName )

                if signal == SIG_TERMINATE then
            DONE = true 
        end

    end
end
local function main (...)
    local DONE = false

    while not DONE do
        thread:yield()
        local signal, sender_h, handleName = thread:getSignal()
        assert( signal, "Assert Failed")

        if signal == SIG_TERMINATE then 
            return 
        end

        if signal == SIG_READY then
            print( tostring(signal), handleName )
            print( tostring( sender_h))
            DONE = true 
        end        
    end
    print("Main exiting")
end

local function startSuiteThreadContext()

    main_h, errorMsg = thread:create( 30, main )
    assert( main_h ~= nil, errorMsg )

    local wasSent, errorMsg = thread:sendSignal( main_h, SIG_READY, "main_h" )
    assert( wasSent, "Assert Failed")

end

startSuiteThreadContext()