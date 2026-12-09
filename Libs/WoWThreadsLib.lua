--=================================================================================
-- Filename: WoWThreadsLib.lua
-- Author: Michael Peterson
-- Date: October, 2026
--=================================================================================
local ADDON_NAME, nswt = ...

local core  = nswt.Core
local post  = nswt.PostMessages
-- local utils = nswt.UtilsLib
local Lt     = nswt.Locales.Lt

--=============== Create As A Libstub Library ===========
-- Configure WoWThreadsLib as a LibStub managed library
local libName, _, localizedVersion, _ = core:getLibInfo()
local thread, oldVersion = LibStub:NewLibrary( libName, localizedVersion )
if not thread then return end  -- no upgrade needed
--=======================================================
--                                  LOCAL DATA
local CURRENT_THREAD       = nil -- when this is nil, the caller is the WoW.exe (game client)
local DEFAULT_YIELD_TICS    = 1
local THREAD_SEQUENCE_ID    = 4 -- a number representing the order in which the thread was created

local THREAD_EXIT_NORMAL    = 1
local THREAD_EXIT_ERROR     = 2

local threadControlBlock    = {} -- Table to hold all running and suspended threads
local sleepTable            = {} -- Table for threads waiting on a condition
local morgue                = {}
local metrics               = {}

local WoWClockTicInterval   = 1/GetFramerate() -- approx 16.7 ms on a 60Hz system
local debuggingIsEnabled    = true
local SUCCESSFUL            = true 
local FAILED                = false

--=======================================
--                      NUMERIC CONSTANTS
-- =====================================================================
local TH_COROUTINE          = 1 -- the coroutine created to execute the thread's function
local TH_COROUTINE_ARGS     = 2
local TH_UNIQUE_ID          = 3 -- a number representing the order in which the thread was created
local TH_PENDING_SIGNALS    = 4 -- a table of a thread's currently pending signals
local TH_TICS_PER_YIELD     = 5 -- the number of frame updates for which a thread must suspend after a yield.
local TH_REMAINING_TICS     = 6
local TH_RESUMPTIONS        = 7 -- the number of times a thread yields
local TH_CHILDREN           = 8
local TH_THREAD_PARENT      = 9
local TH_STATE              = 10 -- "suspended", "dead"
local TH_TIME_CREATED       = 11 -- timestamped from debugprofilestop()
local TH_TIME_COMPLETED     = 12 -- timestamped from debugprofilestop()
local TH_COMPLETION_DATA    = 13 -- contain normal function return values
local TH_COROUTINE_ERROR    = 14
local TH_DEBUG_INFO         = 15
local TH_WAKEUP_DATA        = 16 -- optional data passed to a thread when it is woken up from sleep

local TH_NUM_HANDLE_ELEMENTS = TH_WAKEUP_DATA


-- Each thread has a signal queue. Each element in the signal queue contain
-- a sigEntry, tuple consisting of 3 elements: the signal, the sending thread, 
-- optional data (often termed the signal's payload). 
-- Example: sigTable = {signalValue, sender_h, [,...] }, where ... contains an
-- untyped and optional payload.
-- 
thread.SIG_READY            = 1 -- signal target_h the sender_h is ready.
thread.SIG_START            = 2 -- signal target_h that it is to start.
thread.SIG_STOP             = 3 -- signal a thread to stop its activities.
thread.SIG_TASK_COMPLETE    = 4 -- signal target_h that the sender_h is done
thread.SIG_ALERT            = 5 -- schedule target_h for immediate execution
thread.SIG_CONDITION_MET    = 6 -- resumes target_h waiting for a condition of occur
thread.SIG_TERMINATE        = 7 -- target_h is to terminate itself upon receipt.
thread.SIG_NONE_PENDING     = 8 -- signal queue is empty.

thread.signalTable = {
    SIG_READY           = thread.SIG_READY,
    SIG_START           = thread.SIG_START,
    SIG_STOP            = thread.SIG_STOP,
    SIG_TASK_COMPLETE   = thread.SIG_TASK_COMPLETE,
    SIG_ALERT           = thread.SIG_ALERT,
    SIG_CONDITION_MET   = thread.SIG_CONDITION_MET,
    SIG_TERMINATE       = thread.SIG_TERMINATE,
    SIG_NONE_PENDING    = thread.SIG_NONE_PENDING,
}
local SIG_NUM_SIGNALS   = SIG_NONE_PENDING

local SIG_READY         = thread.SIG_READY
local SIG_START         = thread.SIG_START
local SIG_STOP          = thread.SIG_STOP
local SIG_TASK_COMPLETE = thread.SIG_TASK_COMPLETE
local SIG_ALERT         = thread.SIG_ALERT
local SIG_CONDITION_MET = thread.SIG_CONDITION_MET
local SIG_TERMINATE     = thread.SIG_TERMINATE
local SIG_NONE_PENDING  = thread.SIG_NONE_PENDING

thread.signalNameTable = {
    "SIG_READY",
    "SIG_START",
    "SIG_STOP",
    "SIG_TASK_COMPLETE",
    "SIG_ALERT",
    "SIG_CONDITION_MET",
    "SIG_TERMINATE",
    "SIG_NONE_PENDING"
}
local signalNameTable = thread.signalNameTable

-- enumerated sigEntry indices
local SIG_SIGNAL  = 1
local SIG_SENDER  = 2
local SIG_PAYLOAD = 3

local CYAN = "|cff00FFFF"
local RED  = "|cffFF4040"
local GOLD = "|cffFFD100"
local END  = "|r"

local METRICS_ID                = 1
local METRICS_LIFETIME          = 2  
local METRICS_TICS_PER_YIELD    = 3
local METRICS_RESUMPTIONS       = 4

--================================================================
--                     LOCAL FUNCTIONS 
-- --================================================================
local function dbgPrefix(stackTrace)
    stackTrace = stackTrace or debugstack(2)

    local fileName, lineNumber =
        stackTrace:match("[\\/]([^\\/:]+):(%d+)")

    if not fileName then
        return UNKNOWN_PREFIX
    end

    return string.format("[%s:%s] ", fileName, lineNumber)
end
local function dbgPrint(...)
    local prefix = dbgPrefix(debugstack(2))
    local args = { n = select("#", ...), ... }

    for i = 1, args.n do
        args[i] = tostring(args[i])
    end

    prefix = string.format("|cffff9900%s|r", prefix)

    print(prefix .. table.concat(args, " "))
end
local function packArgs(...)
    return {
        n = select("#", ...), ...
    }
end
local function unpackArgs(args)

    assert(
        type(args) == "table",
        string.format(
            "unpackArgs() expected table, got %s (%s)",
            type(args),
            tostring(args)
        )
    )

    assert(
        args.n ~= nil,
        "unpackArgs(): missing n field"
    )

    return unpack(args, 1, args.n)
end
local function copyPackedArgs(args)

    assert(type(args) == "table",
        "copyPackedArgs(): expected packed args table")

    local copy = {
        n = args.n
    }

    for i = 1, args.n do
        copy[i] = args[i]
    end

    return copy
end
local function colorize(text, r,g,b )
    return string.format(
        "|cff%02X%02X%02X%s|r",
        r * 255,
        g * 255,
        b * 255,
        text
    )
end
local function strip( dbgTrace )
    trace = dbgTrace:gsub("^.*[/\\]", "")
    trace = dbgTrace:gsub("^(.-:%d+):%s*", "%1 - ")
    return dbgTrace
end

local function dbgLog( prefix, logMsg )
    if not debuggingIsEnabled then return end

    if prefix == nil then
        error( "prefix was nil")
    end

    if logMsg == nil then
        error( "logMsg was nil" )
    end
         
    local logMsg = string.format("%s %s\n", colorize(prefix, 0, 1, 0.5), logMsg )
    post:message( logMsg )
end
local function formatErrorMsg( prefix, msg, fn )
    local errorMsg = string.format("Error in %s (%s) - %s\n", fn, prefix , msg )
    return errorMsg 
end

local function insertStats( thread_h )
    
    local threadId 		= thread_h[TH_UNIQUE_ID]
    local lifetime 		= thread_h[TH_TIME_COMPLETED] - thread_h[TH_TIME_CREATED]
    local ticsPerYield  = thread_h[TH_TICS_PER_YIELD]
    local resumptions 	= thread_h[TH_RESUMPTIONS]

    local stats = {threadId, lifetime, ticsPerYield, resumptions }
    table.insert( metrics, stats )
end
-- entry = {threadId, lifetime, ticsPerYield, resumptions }
local function getThreadMetrics( thread_h )
    local threadId = thread_h[TH_UNIQUE_ID]
    for _, stats in ipairs(metrics) do
        if stats[METRICS_ID] == threadId then
            return stats, nil
        end
    end
    return nil, Lt["TH_NOT_FOUIND"]
end
local function coroutineIsDead(thread_h)
    local dead = false

    if thread_h == nil then
        return nil, Lt["TH_HANDLE_NIL"]
    end
    if thread_h[TH_COROUTINE] == nil then
        return nil, Lt["TH_COROUTINE_NIL"]
    end

    local status = coroutine.status( H[TH_COROUTINE])
    if status == "dead" then
        dead = true
    end
    return dead
end
local function getThreadState( thread_h )
    return thread_h[TH_STATE]
end
local function threadIsInMorgue( thread_h )
    local Id = thread_h[TH_UNIQUE_ID]
    for _, entry in ipairs(morgue) do
        local entryId = entry[TH_UNIQUE_ID]
        if entryId == Id then
            return true
        end
    end
	return false
end
local function validateHandle(H)
    assert(type(H)                      == "table",  string.format("Expected table, got %s\n", tostring(type(H) )))
    assert(type(H[TH_COROUTINE])        == "thread", string.format("Expected thread, got %s\n", tostring( type(H[TH_COROUTINE] ))))
    assert(type(H[TH_PENDING_SIGNALS])  == "table",  string.format("Expected table, got %s\n", tostring( type(H[TH_PENDING_SIGNALS] ))))
    assert(type(H[TH_CHILDREN])         == "table",  string.format("Expected table, got %s\n", tostring( type(H[TH_CHILDREN] ))))
    assert(type(H[TH_DEBUG_INFO])       == "table",  string.format("Expected Table, got %s\n", tostring( type(H[TH_DEBUG_INFO] ))))    -- assert(#H == TH_NUM_HANDLE_ELEMENTS )
end
local function createHandle( yieldInterval, func, ...)
    if yieldInterval < DEFAULT_YIELD_TICS then
        yieldInterval = DEFAULT_YIELD_TICS
    end

    local packedArgs = packArgs(...)

    THREAD_SEQUENCE_ID = THREAD_SEQUENCE_ID + 1

    local threadHandle = {
        [TH_COROUTINE]          = coroutine.create(func),
        [TH_COROUTINE_ARGS]     = packedArgs,
        [TH_UNIQUE_ID]          = THREAD_SEQUENCE_ID,
        [TH_PENDING_SIGNALS]    = {},
        [TH_TICS_PER_YIELD]     = yieldInterval,
        [TH_REMAINING_TICS]     = 1,
        [TH_RESUMPTIONS]        = 0,
        [TH_CHILDREN]           = {},
        [TH_THREAD_PARENT]      = {},
        [TH_STATE]              = "suspended",
        [TH_TIME_CREATED]       = debugprofilestop(),
        [TH_TIME_COMPLETED]     = 0,
        [TH_COMPLETION_DATA]    = {},
        [TH_COROUTINE_ERROR]    = {},
        [TH_DEBUG_INFO] = {
            startupArgs = copyPackedArgs( packedArgs ),
            errors = {},            -- error = {errorMsg, stackTrace}
            },
        [TH_WAKEUP_DATA]            = 0,
        }
    return threadHandle
end
local function moveToMorgue( thread_h )
    for i, entry in ipairs( threadControlBlock ) do
        if entry[TH_UNIQUE_ID] == thread_h[TH_UNIQUE_ID] then
            table.remove( threadControlBlock, i )
            table.insert( morgue, thread_h)
            local logMsg = string.format("Thread[%d] moved to morgue.", thread_h[TH_UNIQUE_ID])
            dbgLog( dbgPrefix(), logMsg )
            return true, nil
        end
    end
    return false, Lt["TH_NOT_FOUND"]
end
local function signalIsValid(signal)
    if signal == nil then
        return nil, Lt["TH_PARAM_NIL"]
    end

    if type(signal) ~= "number" then
        return nil, Lt["TH_PARAM_INVALID_TYPE"]
    end

    if signal < SIG_READY then
        return nil, Lt["SIGNAL_OUT_OF_RANGE"]
    end
    if signal > SIG_NONE_PENDING  then
        return nil, Lt["SIGNAL_OUT_OF_RANGE"]
    end
    return true, nil
end
local function isInSleepTable(H)
    for _, entry in ipairs(sleepTable) do
        if entry[TH_UNIQUE_ID] == H[TH_UNIQUE_ID] then
            return true
        end
    end
    return false
end
local function wakeupThread(H)
    local transferred = false

    for i, entry in ipairs(sleepTable ) do
        if entry[TH_UNIQUE_ID] == H[TH_UNIQUE_ID] then
            table.remove( sleepTable, i ) 
            table.insert( threadControlBlock, H ) 
            H[TH_REMAINING_TICS] = H[TH_TICS_PER_YIELD]
            local logMsg = string.format("Thread[%d] moved from sleep table into thread control block.", H[TH_UNIQUE_ID])	
            dbgLog( dbgPrefix(), logMsg )
            return true, nil      
        end
    end
    return false, Lt["TH_NOT_FOUND"]
end

--------------------------------------------------------------------
-- processCompletionResults()
-- Interprets the raw completion results captured from the final
-- coroutine.resume() and derives an exit classification.
-- H[TH_COMPLETION_DATA] contains:
--      { true,  ...returns... }
-- or
--      { false, errorMessage }
---------------------------------------------------------------
local function completionStatus(H)

    local raw = H[TH_COMPLETION_DATA]
    if not raw then
        return nil
    end
    if raw[1] then
        return Lt["TH_EXIT_NORMAL"], THREAD_EXIT_NORMAL
    end
    return Lt["TH_EXIT_ERROR"], THREAD_EXIT_ERROR 
end
local function completionError(H)

    assert(H)

    local raw = H[TH_COMPLETION_DATA]

    if not raw then
        return nil
    end

    if raw[1] then
        return nil
    end

    return raw[2]
end
local function completionValues(H)
    local raw = H[TH_COMPLETION_DATA]
    if not raw then
        return nil
    end
    if not raw[1] then
        return nil
    end
    return select(
        2,
        unpackArgs(raw)
    )
end

local function resumeThread(H)
    local co = H[TH_COROUTINE]

    -- Resume coroutine
    CURRENT_THREAD = H
    H[TH_COMPLETION_DATA] = packArgs(
        coroutine.resume( co, unpackArgs(H[TH_COROUTINE_ARGS])))

    CURRENT_THREAD = nil

    -- Startup arguments are consumed once. Hence the empty args below
    H[TH_COROUTINE_ARGS] = packArgs()

    H[TH_STATE] = coroutine.status( co )
    if H[TH_STATE] == "dead" then
        moveToMorgue(H)
    end
end
--================================================================
--                     PUBLIC (EXPORTED) SERVICES               ==
--================================================================
--[[@Begin
### Signature:
    thread_h, errorMsg = thread:create(yieldInterval, threadFunction [, ...])

#### 
    Creates a new executable thread and returns its thread handle (thread_h).
    The thread handle is the opaque reference used internally by WoWThreadsLib
    to manage, schedule, and track the coroutine associated with the thread.

####  Parameters:
    - yieldInterval (number)
        The number of frame updates the new thread will suspend before its first
        execution. On a 60 FPS system, the duration of one frame is approximately 
        16.7 milliseconds. For example, 60 tics is roughly one second.

    - threadFunction (function)
        The function the thread will execute. In POSIX terminology, this is the
        thread’s “action routine.” WoWThreadsLib invokes this function inside a
        coroutine context managed by the library.

    - ... (varargs, optional)
        Additional arguments to pass to the threadFunction when the thread begins
        execution.

####  Returns:
    - Success:
        A valid thread handle (thread_h) and nil for errorMsg.
    - Failure:
        A nil thread handle and an error message describing the failure.
        Error messages include:
            • the file name
            • the line number
            • the diagnostic message
            • the calling function

        Example:
            If FooBar.lua calls thread:create() at line 45 with an invalid
            yieldInterval value, the error message may look like:

            "[FooBar.lua:45] Unknown or unexpected data type | Caller: thread:create()"

        This indicates that thread:create() rejected one of the arguments due to
        an invalid type.

Usage Example:
    -- thread is to  yield appoximately 1 second between executions.
    local thread_h, errorMsg = thread:create(60, greetings, "Hello World")
    if not thread_h then
        print(errorMsg)
        return
    end
@End]]
function thread:create( yieldInterval, threadFunction,... )    
    local fname = "thread:create()"
    local parent_h = nil

    if yieldInterval == nil then
        local location = string.format("%s at %s\n", fname, dbgPrefix() )
        local errorMsg = Lt["TH_PARAM_NIL"]
        return nil, errorMsg 
    end

    if type( yieldInterval) ~= "number" then
        local location = string.format("%s at %s\n", fname, dbgPrefix() )
        local errorMsg = Lt["TH_PARAM_INVALID_TYPE"]
        return nil, errorMsg 
    end

    if threadFunction == nil then
        local errorMsg = string.format("%s %s - %s\n", dbgPrefix(), fname, Lt["TH_PARAM_NIL"] )
        return nil, errorMsg 
    end
    if type(threadFunction) ~= "function" then
        local errorMsg = string.format("%s ERROR %s\n",  dbgPrefix(), fname, Lt["TH_PARAM_INVALID_TYPE"] )
        return nil, errorMsg 
    end

    local handle = createHandle( yieldInterval, threadFunction, ... )

    if CURRENT_THREAD ~= nil then
        handle[TH_THREAD_PARENT] = CURRENT_THREAD
        table.insert( CURRENT_THREAD[TH_CHILDREN], handle )
    end

    table.insert( threadControlBlock, handle )

    local logMsg = string.format( "Thread[%d] inserted into TCB.",handle[TH_UNIQUE_ID])
    dbgLog( dbgPrefix(), logMsg )
    return handle, nil
end
--[[@Begin
### Signature: 
    thread:yield()
#### 
    Suspends the calling thread for the number of tics (frame updates) specified in the yieldInterval parameter of the 
    calling thread's create function. Note that thread:yield() is always fatal if the caller is 
        NOT a thread.
####  Parameters:
- None.
####  Returns:
- None
####  Usage:
    local DONE = false
	while not DONE do
		thread:yield()  -- suspend the thread for its specified yieldInterval interval
		local sigEntry = thread:getSignal()
		if sigEntry[1] == SIG_TERMINATE then
			DONE = true
        else
            -- Do some work
        end	
	end
@End]]
function thread:yield()
    local fname = "thread:yield()"

    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname )
        print( errorMsg )
        return nil, errorMsg
    end
    coroutine.yield()
end

--[[@Begin
*** Signature: 
    local delayInterval, errorMsg = thread:delay( delayInterval )
####   
    Suspends the calling thread for the specified number of frame updates (also
    called 'tics'). 
    Note: when signaled, delayed threads respond as normal. Note: thread:delay()
    is always fatal if the caller is not a thread.
####  Parameters:
-   delayInterval (number): the number of frames the thread is to be delayed.
    Note that when the delay has expired, the thread's original delay interval
    will have been restored.
####  Returns:
-   Success: the actual number of frames the thread had been delayed. The errorMsg is set to nil.
-   Failure: If and function the errorMsg parameter contains an error message.
####  Usage:
    ```-- delay a thread 1 minute
    local actualDelay, errorMsg = thread:delay( 3600 )
    if actualDelay == nil then 
        print( errorMsg) 
        return 
    end
    ```
@End]]
function thread:delay(tics)
    local fname = "thread:delay()"

    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname)
        return nil, errorMsg
    end
    if tics == nil then
        local location = string.format( "%s at %s\n", fname, dbgPrefix())
        local errorMsg = Lt["TH_PARAM_NIL"]
        return nil, errorMsg 
    end
    if type(tics) ~= "number" then
        local location = string.format( "%s at %s\n", fname, dbgPrefix())
        local errorMsg = Lt["TH_PARAM_INVALID_TYPE"]
		return nil, errorMsg 
    end
    local H = CURRENT_THREAD
    
    H[TH_REMAINING_TICS] = tics + H[TH_TICS_PER_YIELD]
    coroutine.yield()
end
--[[@Begin
### Signature: 
####  
####  Parameters:
####  Returns: 
####  Usage:
@End]]
function thread:isSleeping( thread_h )
    local fname = "thread:isSleeping()"
    local errorMsg = nil

    if thread_h == nil then
        errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_HANDLE_NIL"], fname )
        return false, errorMsg
    end
    
    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        errorMsg = formatErrorMsg(dbgPrefix(), errorMsg, fname )
        return false, errorMsg
    end
    
    if not isInSleepTable( thread_h ) then
        errorMsg = formatErrorMsg( dbgPrefix(), Lt["TH_NOT_SLEEPING"], fname )
        return false, errorMsg
    end
    return true, nil
end
--[[@Begin
### Signature: 
local wakeupData, errorMsg = thread:getWakeupData( thread_h)
####
    Gets the wakeup data from a heretofore sleeping thread.
    NOTE: this service is only valid for threads that have been woken up from sleep.
####  Parameters:
- thread_h (handle): The handle of the thread whose wakeup data is to be retrieved. 
If nil, the calling thread's wakeup data is returned.
####  Returns: 
- Success: The data passed to the thread in the thread:wakeup() call. note: if no 
            data was passed, wakeupData will be nil. errorMsg is set to nil.
- Failure: dataSet is nil with non-nil errorMsge (string).
####  Usage:
```
     local dataSet, errorMsg = thread:getWakeupData( thread_h )
     if not dataSet then
         print( errorMsg )
     end
```
@End]]
function thread:getWakeupData( thread_h )
    local fname = "thread:getWakeupData()"

    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname)
        return nil, errorMsg
    end
    if thread_h == nil then
        thread_h = CURRENT_THREAD
    else
        local ret1, errorMsg = pcall( validateHandle, thread_h )
        if not ret1 then
            errorMsg = formatErrorMsg(dbgPrefix(), errorMsg, fname )
            return nil, errorMsg
        end
    end

    if thread_h[TH_WAKEUP_DATA] == 0 then
        return nil, nil
    end
    return unpackArgs(thread_h[TH_WAKEUP_DATA]), nil
end
--[[@Begin
### Signature: 
local success, errorMsg = thread:wakeup( thread_h, ... )
####
    Wakes a sleeping thread and optionally passes data to it.
####  Parameters:
- thread_h (handle): The handle of the thread to be awakened.
- ... (optional): Data to pass to the thread when it is woken up.
####  Returns: 
- Success: true, nil
- Failure: false, errorMsg
####  Usage:
```
    local dateSet = { "Hello World", 42, {1,2,3,4,5} }
    if not thread:wakeup( thread_h, dataSet) then
        print( errorMsg )
    end
    local dataSet, errorMsg = thread:getWakeupData( thread_h )
    if not dataSet then
        print( errorMsg )
    end
@End]]
function thread:wakeup( sleeping_h, ... )
    local fname = "thread:wakeup()"
    local errorMsg = nil
    
    if sleeping_h == nil then
        errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_HANDLE_NIL"], fname )
        return false, errorMsg
    end
    
    local ret1, errorMsg = pcall( validateHandle, sleeping_h )
    if not ret1 then
        errorMsg = formatErrorMsg(dbgPrefix(), errorMsg, fname )
        return false, errorMsg
    end
    
    if not isInSleepTable( sleeping_h ) then
        errorMsg = formatErrorMsg( dbgPrefix(), Lt["TH_NOT_SLEEPING"], fname )
        return false, errorMsg
    end

    local successful, errorMsg = wakeupThread( sleeping_h )
    if not successful then
        local errorMsg = formatErrorMsg( dbgPrefix(), errorMsg, fname )
        return false, errorMsg
    end
    sleeping_h[TH_WAKEUP_DATA] = packArgs(...)
    return true, nil
end
--[[@Begin
### Signature: 
####   
####  Parameters:
####  Returns: 
- success (boolean): true if the calling thread was successfully moved into the sleep table, otherwise false.
####  Usage:
@End]]
function thread:sleep()
    local fname = "thread:sleep()"

    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname)
        return false, errorMsg
    end
    local H = CURRENT_THREAD

    for i = #threadControlBlock, 1, -1 do
        local entry = threadControlBlock[i]
        if entry[TH_UNIQUE_ID] == H[TH_UNIQUE_ID] then
            table.remove( threadControlBlock, i )
            table.insert( sleepTable, H )
            transferred = true
        end
    end
    if transferred then
        local logMsg = string.format("Thread[%d] moved from TCB into sleepTable.", H[TH_UNIQUE_ID])
        dbgLog( dbgPrefix(), logMsg )
        coroutine.yield()
        return true, nil
    end

    local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_NOT_FOUND"], fname)
    return false, errorMsg
end
--[[@Begin
### Signature:
    thread_h, errorMsg = thread:getSelf()
####   
    Gets the handle of the calling thread.
####  Parameters:
- None
####  Returns:
- Success: returns a thread handle and its numerical Id.
- Failure string): if called from a non-thread context, this return value contains the error message.
@End]]
function thread:getSelf()
    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname)
        return nil, nil, errorMsg
    end
    return CURRENT_THREAD, CURRENT_THREAD[TH_UNIQUE_ID], nil
end

--[[@Begin
### Signature: 
    local parent_h, errorMsg = thread:getParent( [thread_h] )
#### 
    Gets the specified thread's parent. NOTE: if the the thread was created 
    by the WoW client it will not have a parent.
    Note: In this document all threads created by the WoW client (WoW.exe)
    are termed primary threads.
####  Parameters:
-   thread_h (handle, optional): if nil, then the calling thread's parent is returned.
####  Returns:
-   parent_h (table): returns the handle of the parent thread and the errorMsg is set to nil.
-   errorMsg (string): if parent_h is nil, this return value contains the error message.
####  Usage:
    local parent_h, errorMsg = thread:getParent( thread_h )
    if parent_h == nil then 
        print( errorMsg, errorMsg[2])
    end
@End]]
function thread:getParent( thread_h )
    local fname = "thread:getParent()"
    
    if thread_h == nil then
        thread_h = CURRENT_THREAD
    else
        local ret1, errorMsg = pcall( validateHandle, thread_h )
        if not ret1 then
            return nil, errorMsg
        end
    end

	return thread_h[TH_THREAD_PARENT], nil
end

--[[@Begin
### Signature: 
    local children, errorMsg = thread:getChildren( [parent_h] )
####   
    Obtains a table of the handles of the specified thread's children.
Parameters
-   parent_h (handle, optional). If nil, then a table of child threads belongingto the calling 
    thread is returned.
Returns
-   children (table): returns a table of zero or more thread handles and the errorMsg is set to nil.
    Note: If the thread has no children, the returned table will be empty, i.e., #children == 0
####  Usage:
    local children, errorMsg = thread:getChildren( parent_h )
    if not children then 
        print( errorMsg ) 
    end
@End]]

function thread:getChildren(parent_h)
    local fname = "thread:getChildren()"
    local errorMsg = nil
    

    if parent_h == nil then
        return H[TH_CHILDREN], nil
    else
        local ret1, errorMsg = pcall( validateHandle, parent_h )
        if not ret1 then
            return nil, errorMsg
        end
    end
    return parent_h[TH_CHILDREN], nil
end
--[[@Begin
### Signature: 
    
local wasSent, errorMsg = thread:sendSignal( target_h, signaValue [,...] )

#### 
    Sends a signal to the specified thread. Note: a return value of true only means 
    the signal was delivered. It does mean the signal has been retrieved by the target thread.

####  Parameters: 

-   thread_h (handle): The thread to which the signal is to be sent. 
-   signalValue (number): the signal being sent.
-   ... (varargs, optional) Data (including functions) to be passed to the receiving thread.
####  Returns:

-   wasSent (boolean): true if the signal was inserted into the target thread's signal queue.
    otherwise false.
- If not successful, the error message contains error information.

####  Usage:
    local wasSent, errorMsg = thread:sendSignal( target_h, thread.signal, data )
    if not wasSent then 
        print errorMsg )
    end
@End]]
function thread:sendSignal( target_h, signal, ... )
    local fname = "thread:sendSignal()"
    local handleName, elapsedMs = ...

    local ret1, errorMsg = pcall( validateHandle, target_h )
    if not ret1 then
        post:message( string.format("%s in %s at %s\n",
                        Lt["TH_HANDLE_INVALID"], 
                        fname, debugstack(2)))
                        -- dbgPrefix()))
        return nil, errorMsg
    end

    local isValid, errorMsg = signalIsValid(signal)
	if not isValid then
        local errorMsg = formatErrorMsg(dbgPrefix(), errorMsg, fname )
        return false, errorMsg
    end

    local inTable = isInSleepTable(target_h)
    if inTable then
        local errorMsg = formatErrorMsg( dbgPrefix(), Lt["TH_IS_SLEEPING"], fname)
        return false, errorMsg
    end
    if target_h[TH_STATE] == "dead" then
        local errorMsg = formatErrorMsg( dbgPrefix(), Lt["TH_STATE_IS_DEAD"], fname )
        return false, errorMsg
    end

	-- Initialize and insert an entry into the recipient thread's signalTable
    local sender_h = CURRENT_THREAD
	local sigEntry = {signal, sender_h, packArgs(...) }

    table.insert( target_h[TH_PENDING_SIGNALS], sigEntry )

	if signal == SIG_ALERT then
        target_h[TH_REMAINING_TICS] = 1
    end

	return true, nil
end
--[[@Begin
### Signature: 
    local signal, sender_h, ... = thread:getSignal()
#### 
    The retrieval semantics of the thread's signal queue is FIFO. Retrieving
    a signal removes and returns the signal that has been waiting in the
    calling thread's signal queue the longest.
    This service may only be called from thread created by thread:create(). 
    Calling from the game client (WoW.exe) is fatal.
####  Parameters:
-   None
####  Returns:
-   SIG_NONE_PENDING: Returned when no signals are pending in the calling thread's signal queue.
-   Success: A signal (number), sender_h, and an optional payload (varargs). The signal is one of
    the enumerated constant below. The sender_h is the handle of the thread that sent the signal. 
    The payload is any data associated with the signal.
```
        local SIG_READY         = thread.SIG_READY -- 1
        local SIG_START         = thread.SIG_START -- 2
        local SIG_STOP          = thread.SIG_STOP1 -- 3
        local SIG_TASK_COMPLETE = thread.SIG_TASK_COMPLETE  -- 4
        local SIG_ALERT         = thread.SIG_ALERT  --5
        local SIG_CONDITION_MET = thread.SIG_CONDITION_MET  --6
        local SIG_TERMINATE     = thread.SIG_TERMINATE  -- 7
        local SIG_NONE_PENDING  = thread.SIG_NONE_PENDING   -- 8
```
-   Note: if the sender is the game client (WoW.exe), the sender_h value will be nil
-   ... (varargs): any additional data associated with the signal.
-   No error message is returned.
####  Usage:
NOTE: In Lua 5.1, the unpack() function is used to return table values. This means that the
        unpack( sigEntry ) statement will stop if the sender_h element is nil. 
```
    local signal, sender_h, payload, errorMsg = thread:getSignal()

    -- if not interested in the sender_h,
    local signal, _, payload, errorMsg = thread:getSignal()

    -- if only interested in the signal value,
    local signal, _, _, errorMsg = thread:getSignal()
```
@End]]
function thread:getSignal()
    local fname = "thread:getSignal()"

    if not CURRENT_THREAD then
        local errorMsg = formatErrorMsg(dbgPrefix(), Lt["TH_INVALID_THREAD_CONTEXT"], fname)
        return nil, nil, nil, errorMsg
    end
    local H = CURRENT_THREAD

    local numPendingSignals = #H[TH_PENDING_SIGNALS]
    if numPendingSignals == 0 then        
        return SIG_NONE_PENDING, nil, nil
    end

    local sigEntry = table.remove( H[TH_PENDING_SIGNALS], 1 )

    if sigEntry[SIG_PAYLOAD] then
        -- Return all three sigEntry elements: signal, sender_h, and payload (varargs)
        return sigEntry[SIG_SIGNAL],
               sigEntry[SIG_SENDER],
               unpackArgs(sigEntry[SIG_PAYLOAD]),
               nil
    end

    -- payload is nil, so return only the signal, sender_h. 
    return sigEntry[SIG_SIGNAL], sigEntry[SIG_SENDER]
end
--[[@Begin
### Signature: 
    local signalName, errorMsg = thread:getSignalName( signal )
####   
    Gets the string name of the specified signal value. for example, when 
    submitting the numerical constant, the service returns the string, 
    "SIG_ALERT"
####  Parameters:
- signal (number): the numerical signal whose name is to be returned.
####  Returns:
- signalName (string): returns the name associated with the signal value and the errorMsg is set to nil.
- errorMsg: On success nil is returned. On failureerrorMsg parameter contains an error message.)
####  Usage:
    ```
    ocal signalName, errorMsg = thread:getSignalName( signal )
    if signalName == nil then print( errorMsg ) return end```
@End]]
function thread:getSignalName(signal)
    local fname = "thread:getSignalName()"
    
    local errorMsg = nil
	local signalName = nil

    local isValid, errorMsg = signalIsValid(signal)
    if not isValid then
		errorMsg = formatErrorMsg( dbgPrefix(), errorMsg, fname )
        return nil, errorMsg
    end
	local signalName = signalNameTable[signal]

    return signalName, errorMsg
end

--========================================================
--          THREAD MANAGEMENT SERVICES
--========================================================
--[[@Begin
### Signature: 
####   
####  Parameters:
####  Returns: 
####  Usage:
@End]]
function thread:getCompletionError(thread_h)
    -- check for nil thread
    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        return nil, errorMsg
    end
    if thread_h[TH_STATE] ~= "dead" then
        return nil, Lt["TH_NOT_DEAD"]
    end

    return completionError(thread_h)
end
--[[@Begin
### Signature: 
####   
####  Parameters:
####  Returns: 
####  Usage:
@End]]
function thread:getReturnValues( thread_h )
    -- check nil thread
    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        return nil, errorMsg
    end
    if thread_h[TH_STATE] ~= "dead" then
        return nil, Lt["TH_NOT_DEAD"]
    end
    return completionValues(thread_h)
end
--[[@Begin

### Signature: 
    local completionStatus, errorMsg = thread:getCompletionStatus( thread_h) 
####   
    Interprets the raw completion results captured from the thread's coroutine's final resume.
####
Parameters:
- thread_h (handle): 
####  Returns: 
    completionStatus (string): "thread completed normally" or "thread completed with error"
    If the thread has not completed, the errorMsg will contain an error message.
####  Usage:
    local state, errorMsg = thread:getCompletionStatus( thread_h )
@End]]
function thread:getCompletionStatus( thread_h )
    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        return nil, errorMsg
    end
    if thread_h[TH_STATE] ~= "dead" then
        return nil, Lt["TH_NOT_DEAD"]
    end
    return completionStatus( thread_h )
end
function thread:completionError( thread_h)
    -- check for nil thread
    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        return nil, errorMsg
    end
    if thread_h[TH_STATE] ~= "dead" then
        return nil, Lt["TH_NOT_DEAD"]
    end
    return completionError( thread_h )

end


function thread:debuggingIsEnabled()
    return debuggingIsEnabled
end
function thread:enableDebugging()
    debuggingIsEnabled = true
end
function thread:disableDebugging()
    debuggingIsEnabled = false
end
--[[@Begin
### Signature: 
    local signalCount, errorMsg = thread:getSignalCount()
####   
    Gets the number of pending signals for the calling thread. Note, the function
    is always fatal if the caller is not a thread.
####  Parameters:
- None
####  Returns:
- Success: returns the number of the signals waiting to be retrieved (i.e., in
    the thread's signal queue). The errorMsg parameter will be nil.
- Failure: nil is returned, and the errorMsg parameter contains an error message.
####  Usage:
    ```
    local sigCount, errorMsg = thread:getNumPendingSignals( thread_h )
    if signalCount == nil then 
        print( errorMsg, errorMsg[2]) return end
    ```
@End]]
function thread:countPendingSignals( thread_h )
    local fname = "thread:countPendingSignals()"

    if thread_h == nil then
        thread_h = CURRENT_THREAD
    else
        local ret1, errorMsg = pcall( validateHandle, thread_h )
        if not ret1 then
            return nil, errorMsg
        end
    end
    return thread_h[TH_PENDING_SIGNALS]
end
--[[@Begin
### Signature: 
    local metrics, errorMsg  = thread:getMetrics( thread_h )
####   
    Obtains a table of the specified thread's basic execution metrics, specifically,
    the lifetime (ms), the ticsPerYield (number), and the number of resumptions (number).
####  Parameters:
- thread_h (handle): the handle of the thread whose metrics are to be retrieved. If the thread had 
    not yet completed the call will fail. The service only
    gets the metrics of a completed ("dead") thread.
####  Returns: 
- entry (table): {threadId, lifetime, ticsPerYield, resumptions }
- nil or errorMsg
####  Usage:
    local metrics, errorMsg = thread:getMetrics( thread_h )
@End]]
function thread:getMetrics( thread_h )
    local fname = "thread:getMetrics()"

    local ret1, errorMsg = pcall( validateHandle, thread_h )
    if not ret1 then
        return nil, errorMsg
    end

    if not coroutineIsDead(thread_h) then
        local errorMsg = formateErrorMsg( dbgPrefix(), Lt["TH_NOT_COMPLETED"], fname )
        return nil, errorMsg
    end
    local stats, errorMsg = getThreadMetrics( thread_h )
    if stats == nil then
        local errorMsg = formatErrorMsg( dbgPrefix() , errorMsg, fname )
		return nil, errorMsg
    end
	return stats, nil
end
--=========================================================
--           NEW FRAME-BASED SCHEDULER
--=========================================================
local function scheduleThreads()
    local numThreads = #threadControlBlock
    if numThreads == 0 then
        return
    end

    -- select the thread to be resumed and pass it to
    -- resumeThread() function
    for i = #threadControlBlock, 1, -1 do
        local H = threadControlBlock[i]
        local status = coroutine.status(H[TH_COROUTINE])
        if status == "suspended" then
            H[TH_REMAINING_TICS] = H[TH_REMAINING_TICS] - 1
            if H[TH_REMAINING_TICS] <= 0 then
                H[TH_REMAINING_TICS] = H[TH_TICS_PER_YIELD]
                local success, errorMsg = resumeThread(H)
            end
        end
    end
end

local schedulerFrame            = nil
local schedulerInitialized      = false
local accumulator               = 0
local schedulerFrame            = nil
local schedulerInitialized      = false

local function schedulerOnUpdate(_, elapsed)
    accumulator = accumulator + elapsed
    while accumulator >= WoWClockTicInterval do
        accumulator = accumulator - WoWClockTicInterval
        scheduleThreads()
    end
end

--[[@Begin
### Signature: 
    local successful = thread:mgmtBootstrap()
####   
- Initializes the runtime system, notably the Thread Control Block (TCB), the Morgue, and the Sleep Table
####  Parameters:
####  Returns: 
    - returns true if the library successfuly initializes
####  Usage:
    -- placed in the Addon's PLAY_LOGIN event handler
    local initialized = thread:mgmtBootstrap()
@End]]
function thread:mgmtBootstrap()
    -- if schedulerInitialized then
    --     return schedulerInitialized
    -- end
    schedulerFrame = CreateFrame("Frame")
    schedulerFrame:SetScript(
        "OnUpdate",
        schedulerOnUpdate
    )
    schedulerInitialized = true
    print(Lt["ADDON_LOADED_MSG"])
    return schedulerInitialized
end
