--=================================================================================
-- Filename: SuiteSleep.lua
-- Author: Michael Peterson
-- Date: October, 2026
--=================================================================================
local ADDON_NAME, nsTests = ...

nsTests.SuiteSleep    = nsTests.SuiteSleep or {}

-- if not ns.CollectResults.loaded then
--     print( "CollectResults.lua not loaded!")
--     return
-- end

local base  = nsTests.Base
local post  = nswt.PostMessages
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
local sleeper_h = nil

local function sleeper(... )
    local handleName = ...
    local _, sleeperId = thread:getSelf()

    post:message( string.format("[41] %s has started (thread[%d])\n", handleName, sleeperId ))

    local success, errorMsg = thread:sleep()
    assert( not success, "Failed assertion. sleeper_h was not awakened.")
    print("sleeper_h has been awakened.")

    -- if we're here it's because main_h
    -- issued a thread:wakeup( sleeper_h) call.
    local wakeupData, errorMsg = thread:getWakeupData()
    print( wakeupData )
    post:message( string.format("[51] %s is awake. wakeupData = %s.\n", handleName, tostring(wakeupData) ))
    assert( wasSent, errorMsg )
end

local function main (...)
    local DONE = false
    local errorMsg = nil
    local sleeping = false
    local handleName = ...

    print( handleName .. " has started." )
    local _, mainId = thread:getSelf()
    post:message( string.format("%s (thread[%d] has started\n", handleName, mainId ))

    sleeper_h, errorMsg = thread:create( 30, sleeper, "sleeper" )
    assert( sleeper_h, errorMsg )
    thread:yield() -- give the sleeper some time to get a nice snooze
    
    while not DONE do
        sleeping, errorMsg = thread:isSleeping( sleeper_h )
        assert( sleeping, errorMsg )
        -- wait 3 seconds then wake the thread.
        if sleeping then
            thread:delay( 180 )
            local sleeping, errorMsg = thread:wakeup( sleeper_h, "Hello World" )
            assert( sleeping, errorMsg )

            local wakeUpData, errorMsg = thread:getWakeupData( sleeper_h )
            assert( wakeUpData, errorMsg )

            post:message( string.format("[81] sleeper_h awake. Sleeper data  %s\n", tostring(wakeUpData) ) )
            DONE = true
        end
    end
    print( "main_h has completed." )

    local limit = 10
    local count = 0
    while not DONE do
        thread:yield()
        count = count + 1
        if count >= limit then
            DONE = true
        end
    end
end

local function startSuiteSleep()
    thread:enableDebugging()
    print( "Starting SuiteSleep test..." )

    main_h, errorMsg = thread:create( 60, main, "main_h" )
    assert( main_h, errorMsg )
    print( "SuiteSleep test initialized." )

end

startSuiteSleep()