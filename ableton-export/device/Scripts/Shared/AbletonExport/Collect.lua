------------------------------------------------------------------------------------------------------------------------
-- Reads the open Maschine project into the plain model Als.lua writes (see the comment at the top of Als.lua).
--
-- Every call into Maschine goes through pcall: an API that differs on this firmware is logged and skipped
-- instead of stopping the export. Note fields have no documented getters in the shipped scripts, so they
-- are found by name (Collect.NOTE_GETTERS) and the names that worked are logged.
------------------------------------------------------------------------------------------------------------------------

local Collect = {}

local function load(Name)
    for _, P in ipairs({ "Scripts/Shared/AbletonExport/" .. Name, "AbletonExport." .. Name, Name }) do
        local Ok, M = pcall(require, P)
        if Ok then return M end
    end
end
local FxMap = load("FxMap")
local MidiEvents = load("MidiEvents")

-- VST3 class ids as Maschine reports them in Module:getInfo():getId()
Collect.MASSIVE_ID = "5653544E694D616D6173736976650000"   -- "VSTNiMamassive"
Collect.REAKTOR_ID = "5653544E6952367265616B746F722036"   -- "VSTNiR6reaktor 6"

Collect.NOTE_GETTERS = {
    pitch = { "getNote", "getPitch" },
    tick = { "getTick", "getPosition", "getPos", "getStart", "getTime", "getStartTick", "getPositionTick" },
    length = { "getLength", "getDuration", "getLengthTick", "getLen" },
    velocity = { "getVelocity", "getVel" },
}

-- Maschine colour index (1 red ... 16 magenta, 0 default) to Live's palette (second row = vivid colours)
Collect.LIVE_COLOR = {
    [0] = 13, 14, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 23, 24, 25, 25, 26, 26,
}

------------------------------------------------------------------------------------------------------------------------
-- helpers

local Log

local function call(Obj, Method, ...)
    if Obj == nil then return nil end
    local OkFn, Fn = pcall(function() return Obj[Method] end)
    if not OkFn or type(Fn) ~= "function" then return nil end
    local Ok, A, B = pcall(Fn, Obj, ...)
    if Ok then return A, B end
    return nil
end

local function param(Obj, Getter)
    local P = call(Obj, Getter)
    return P and call(P, "getValue")
end

-- first getter of Names that works on Obj; remembers which one did
local Found = {}
local function firstOf(Obj, Kind, Names)
    if Found[Kind] then return call(Obj, Found[Kind]) end
    for _, N in ipairs(Names) do
        local V = call(Obj, N)
        if V ~= nil and type(V) ~= "userdata" then
            Found[Kind] = N
            Log("note field " .. Kind .. " -> " .. N .. "()")
            return V
        end
    end
end

local function size(Vec)
    return call(Vec, "size") or 0
end

local function at(Vec, I)
    return call(Vec, "at", I)
end

local function str(V)
    if V == nil then return nil end
    if type(V) == "string" then return V end
    for _, M in ipairs({ "getString", "toString", "str", "c_str", "getPath", "getAbsolutePath" }) do
        local S = call(V, M)
        if type(S) == "string" then return S end
    end
    local Ok, S = pcall(tostring, V)
    return Ok and S or nil
end

local function liveColor(C)
    C = tonumber(C) or 0
    return Collect.LIVE_COLOR[C] or 13
end

------------------------------------------------------------------------------------------------------------------------
-- sounds

-- Methods that might exist on Maschine objects, checked one by one (the objects can't be listed)
Collect.PROBE_NAMES = {
    "getNote", "getPitch", "getTick", "getPosition", "getPos", "getStart", "getTime", "getStartTick", "getPositionTick",
    "getLength", "getDuration", "getLengthTick", "getLen", "getEnd", "getEndTick", "getVelocity", "getVel",
    "getProbability", "getChannel", "isSelected", "getEventPattern", "deltaNormalized",
    "getId", "getName", "getVendor", "getPluginId", "getUniqueId", "getUid", "getType", "getTypeName", "getPath",
    "getFileName", "getFileLocation", "getFilePath", "getLocation", "getAbsolutePath", "getString", "toString", "str",
    "getSample", "getTransactionSample", "getFocusObject", "size", "at", "find", "empty", "getNext", "getPrev",
    "getAudioModule", "getAudio", "getAudioSample", "getSampleRef", "getTempo", "getLengthInBeats", "getNumBeats",
    "getSampler", "getModule", "getEngine", "getMode", "getLoop", "getWarp",
}

-- Lists which of PROBE_NAMES exist on Obj. Never calls them: calling a native method with missing arguments
-- can crash Maschine.
function Collect.probe(Obj)
    if Obj == nil then return "nil" end
    local Found = {}
    for _, N in ipairs(Collect.PROBE_NAMES) do
        local Ok, Fn = pcall(function() return Obj[N] end)
        if Ok and Fn ~= nil then Found[#Found + 1] = N end
    end
    return #Found > 0 and table.concat(Found, " ") or "(none of the probed names)"
end

-- What the sound's chain starts with: kind, display name, module type
local function instrument(Sound)
    local Chain = call(Sound, "getChain")
    local Slots = Chain and call(Chain, "getSlots")
    local Slot = Slots and size(Slots) > 0 and at(Slots, 0)
    if not Slot then return "empty" end
    local Module = call(Slot, "getModule")
    local Info = Module and call(Module, "getInfo")
    local Type = Info and call(Info, "getId")
    local Name = ""
    pcall(function() Name = NI.DATA.SlotAlgorithms.getDisplayName(Slot) or "" end)
    if Name == "" then Name = str(Info and call(Info, "getName")) or "" end
    local Lower = Name:lower()

    if Lower == "massive" then return "massive", Name, Type end
    if Lower:find("reaktor") or Lower:find("monark") then return "monark", Name, Type end
    if Lower == "sampler" or Type == 0 then return "sampler", Name, Type end
    return "plugin", Name, Type
end

function Collect.samplerZone(Sound)
    local Sampler = call(Sound, "getSampler")
    local Zones = Sampler and call(Sampler, "getZones")
    if not Zones then return nil end
    local Zone = call(Zones, "getFocusObject") or at(Zones, 0)
    if not Zone then return nil end
    local TS = call(Zone, "getTransactionSample")
    local Loc = TS and call(TS, "getFileLocation")
    local Path = str(Loc)
    if not Path or Path == "" or not Path:find("/") then
        local Sample = call(Zone, "getSample")
        local Alt = str(Sample and (call(Sample, "getFileLocation") or call(Sample, "getPath")))
        if Alt and Alt:find("/") then Path = Alt end
    end
    if not Path or not Path:find("/") then
        if Log then Log("    no sample path (" .. type(Loc) .. "); zone has: " .. Collect.probe(Zone) .. " | sample has: " .. Collect.probe(TS) .. " | location has: " .. Collect.probe(Loc)) end
        return nil
    end
    return Path, size(Zones)
end

------------------------------------------------------------------------------------------------------------------------
-- notes

-- Maschine's note list only answers :empty(), so note starts are found by halving time windows, and pitches
-- with EventPatternTools.getNoteEventByNote (which returns a note object).
Collect.MAX_QUERIES = 40000
Collect.MAX_SECONDS = 25          -- stop searching notes after this (Maschine may kill a script that blocks too long)
Collect.READ_EVENT_DETAILS = true
Collect.USE_NOTE_OBJECTS = true   -- getNoteEventByNote; false = scan pitches with getSoundNoteEvents only
local Deadline = math.huge
local ProbedEvent = false

local function anyEvents(Pattern, Sound, Tick, Len, Note)
    local Ok, E = pcall(NI.DATA.EventPatternAccess.getSoundNoteEvents, Pattern, Sound, Tick, Len, Note or CONST_INVALID_NOTE or 128)
    if not Ok or not E then return false end
    local Ok2, Empty = pcall(E.empty, E)
    return Ok2 and not Empty
end

local function noteStarts(Pattern, Sound, From, To, Budget)
    local Starts, Stack = {}, { { From, To } }
    while #Stack > 0 and Budget.n > 0 and os.clock() < Deadline do
        local W = table.remove(Stack)
        local A, B = W[1], W[2]
        Budget.n = Budget.n - 1
        if anyEvents(Pattern, Sound, A, B - A) then
            if B - A <= 1 then
                Starts[#Starts + 1] = A
            else
                local M = A + (B - A) // 2
                Stack[#Stack + 1] = { M, B }   -- later half first on the stack: earlier half is popped first
                Stack[#Stack + 1] = { A, M }
            end
        end
    end
    table.sort(Starts)
    return Starts
end

local function eventsAt(Pattern, Sound, Seq, Tick, Budget)
    local Found = {}
    local EPT = NI.DATA.EventPatternTools
    local GE = EPT and EPT.COND_GREATER_EQUAL
    local Low = 0
    while Collect.USE_NOTE_OBJECTS and Seq and GE and Low <= 127 and Budget.n > 0 do
        local Ev
        for _, Flag in ipairs({ false, true }) do
            Budget.n = Budget.n - 1
            if not Collect._loggedByNote then
                Collect._loggedByNote = true
                Log("    first getNoteEventByNote call (if Maschine crashes here, set USE_NOTE_OBJECTS = false)")
            end
            local Ok, E = pcall(EPT.getNoteEventByNote, Seq, Tick, Tick + 1, Low, Flag, GE)
            if Ok and E then Ev = E break end
        end
        local P = Ev and call(Ev, "getNote")
        if not P then break end
        if anyEvents(Pattern, Sound, Tick, 1, P) then Found[#Found + 1] = { pitch = P, event = Ev } end
        Low = P + 1
    end
    if #Found == 0 then  -- no note objects: scan the pitches
        for P = 0, 127 do
            Budget.n = Budget.n - 1
            if anyEvents(Pattern, Sound, Tick, 1, P) then Found[#Found + 1] = { pitch = P } end
        end
    end
    return Found
end

-- A note's velocity. Maschine's scripts can't read it directly, but EventPatternTools.anyNoteEventHasLessVelocity
-- ("is a note here quieter than V?", used by the step sequencer) can: a binary search, 7 questions per note.
Collect.READ_VELOCITY = true
local function velocityOf(Pattern, Sound, Tick, Pitch, Budget)
    local EPT = NI.DATA.EventPatternTools
    if not (Collect.READ_VELOCITY and EPT and EPT.anyNoteEventHasLessVelocity) then return nil end
    if not Collect._loggedVelocity then
        Collect._loggedVelocity = true
        Log("    reading velocities (if Maschine crashes here, set READ_VELOCITY = false)")
    end
    local function quieterThan(V)
        Budget.n = Budget.n - 1
        local Ok, R = pcall(EPT.anyNoteEventHasLessVelocity, Pattern, Sound, Tick, 1, Pitch, V)
        if not Ok then return nil end
        return R == true
    end
    if quieterThan(128) ~= true then return nil end  -- the note must answer, else the query doesn't work here
    local Lo, Hi = 1, 127                            -- the velocity is the largest V with nothing quieter than V
    while Lo < Hi do
        local Mid = math.ceil((Lo + Hi) / 2)
        local Q = quieterThan(Mid)
        if Q == nil then return nil end
        if Q then Hi = Mid - 1 else Lo = Mid end
    end
    return Lo
end

local function patternNotes(Pattern, Sound, Tpb)
    local Start = param(Pattern, "getStartParameter") or 0
    local Length = param(Pattern, "getLengthParameter") or (Tpb * 4)
    local Notes = {}
    local Budget = { n = Collect.MAX_QUERIES }
    local Seq = call(Pattern, "getSoundSequence", Sound)
    local Starts = noteStarts(Pattern, Sound, Start, Start + Length, Budget)
    for i, Tick in ipairs(Starts) do
        local NextStart = Starts[i + 1] or (Start + Length)
        for _, F in ipairs(eventsAt(Pattern, Sound, Seq, Tick, Budget)) do
            local Len, Vel
            if F.event and Collect.READ_EVENT_DETAILS then
                if not ProbedEvent then
                    ProbedEvent = true
                    Log("    note event has: " .. Collect.probe(F.event))
                    Log("    reading note length / velocity (if Maschine crashes here, set READ_EVENT_DETAILS = false)")
                end
                Len = firstOf(F.event, "length", { "getLength" })
                Vel = firstOf(F.event, "velocity", { "getVelocity" })
            end
            if type(Len) ~= "number" or Len <= 0 then Len = math.min(NextStart - Tick, Tpb) end
            if type(Vel) == "number" and Vel > 0 and Vel <= 1 then Vel = Vel * 127 end  -- a 0-1 getter value
            if type(Vel) ~= "number" then Vel = velocityOf(Pattern, Sound, Tick, F.pitch, Budget) end  -- 1-127
            if type(Vel) ~= "number" then Vel = 100 end
            Notes[#Notes + 1] = {
                key = math.floor(F.pitch), time = (Tick - Start) / Tpb, duration = Len / Tpb,
                velocity = math.max(1, math.min(127, math.floor(Vel + 0.5))),
            }
        end
    end
    if Budget.n <= 0 then Log("    note search stopped early (too many queries)") end
    if os.clock() >= Deadline then Log("    note search stopped early (time limit)") end
    return Notes, Length, Start
end

-- Recorded controller events of a clip (mod wheel etc.), read from the saved project file (MidiEvents.lua): the
-- file's event run holding exactly these notes. Returns { { time (beats), cc, value } } or nil.
local ProjectData   -- bytes of the saved project file, set by Collect.project
local CcRuns, CcUsed
function Collect.setProjectFile(Data, LogFn)
    ProjectData = Data
    CcRuns, CcUsed = nil, nil
    if LogFn then Log = LogFn end
end
function Collect.clipControllers(Notes, Start, Length, Tpb, Label)
    if not (MidiEvents and ProjectData and #Notes > 0) then return nil end
    if not CcRuns then
        local Ok, Runs = pcall(MidiEvents.runs, ProjectData)
        CcRuns, CcUsed = Ok and Runs or {}, {}
        if not Ok then Log("    controller events: could not read the project file (" .. tostring(Runs) .. ")") end
        if #CcRuns > 0 then Log(string.format("  project file: %d note runs with controller events", #CcRuns)) end
    end
    if #CcRuns == 0 then return nil end
    local function keys(Offset)
        local K = {}
        for i, N in ipairs(Notes) do K[i] = { math.floor(N.time * Tpb + Offset + 0.5), N.key } end
        return K
    end
    local Base = Start   -- the file's positions: from the pattern's start, or from 0
    local Ccs, Skipped = MidiEvents.take(CcRuns, CcUsed, keys(Start))
    if not Ccs and Start ~= 0 then
        Base = 0
        Ccs, Skipped = MidiEvents.take(CcRuns, CcUsed, keys(0))
    end
    if not Ccs then return nil end
    local Out, Numbers = {}, {}
    for _, C in ipairs(Ccs) do
        local T = (C[1] - Base) / Tpb
        if T >= 0 and T < Length / Tpb then
            Out[#Out + 1] = { T, C[2], C[3] }
            Numbers[C[2]] = (Numbers[C[2]] or 0) + 1
        end
    end
    local List = {}
    for N, Count in pairs(Numbers) do List[#List + 1] = string.format("CC %d (%d)", N, Count) end
    table.sort(List)
    Log(string.format("    %s: controller events %s%s", Label, #List > 0 and table.concat(List, ", ") or "none in the pattern",
        (Skipped or 0) > 0 and string.format(", %d other MIDI events skipped", Skipped) or ""))
    return #Out > 0 and Out or nil
end

------------------------------------------------------------------------------------------------------------------------

-- Returns the model, plus a list of samples to copy ({ src = device path, name = file name }).
-- Live plugin template key for a Maschine plugin display name
Collect.PLUGIN_KEYS = { ["Massive"] = "massive", ["FM8"] = "fm8", ["Reaktor 6"] = "reaktor6" }

-- Maschine effect -> Live device (tag of a device_live_<tag>.xml template)
Collect.LIVE_FX = {
    ["Compressor"] = "Compressor2", ["Gate"] = "Gate", ["Transient Master"] = "DrumBuss",
    ["Limiter"] = "Limiter", ["Maximizer"] = "Limiter", ["EQ"] = "Eq8", ["Filter"] = "AutoFilter",
    ["Cabinet"] = "Cabinet", ["Chorus"] = "Chorus2", ["Flanger"] = "PhaserNew", ["Phaser"] = "PhaserNew",
    ["FM"] = "Shifter", ["Freq Shifter"] = "Shifter", ["Ice"] = "Hybrid", ["Reflex"] = "Hybrid",
    ["Metaverb"] = "Reverb", ["Reverb"] = "Reverb", ["Reverb (Legacy)"] = "Reverb",
    ["Beat Delay"] = "Delay", ["Grain Delay"] = "GrainDelay", ["Grain Stretch"] = "GrainDelay",
    ["Resochord"] = "Resonator", ["Distortion"] = "Overdrive", ["Lofi"] = "Redux2", ["Saturator"] = "Saturator",
    -- effect plugins without a Live reference or not on the Mac
    ["Supercharger"] = "GlueCompressor", ["Supercharger GT"] = "GlueCompressor", ["Phasis"] = "PhaserNew",
}
-- effect plugins copied with their state (device_fx_<key>.xml)
Collect.FX_PLUGIN_KEYS = { ["Raum"] = "raum", ["Replika"] = "replika", ["Solid Bus Comp"] = "solidbuscomp",
                           ["FM8 FX"] = "fm8fx", ["Reaktor 6 FX"] = "reaktor6fx" }

local function slotInfo(Slot)
    local Module = call(Slot, "getModule")
    local Info = Module and call(Module, "getInfo")
    local Name = ""
    pcall(function() Name = NI.DATA.SlotAlgorithms.getDisplayName(Slot) or "" end)
    local ModName = str(Info and call(Info, "getName")) or ""
    local Active = true
    pcall(function() Active = Slot:getActiveParameter():getValue() ~= false end)
    return Module, Name, ModName, Active
end

-- every parameter of an internal module: log lines "Page/Name = text (normalized)", and a table by name (first
-- occurrence) and by position "p<page>/<index>" of { text, norm }
local function dumpParameters(Module)
    local Lines, Params = {}, {}
    pcall(function()
        local Pages = Module:getNumPages(0)
        for Page = 0, math.min(Pages, 16) - 1 do
            for Index = 0, 7 do
                local P = Module:getParameter(0, Page, Index)
                if P then
                    local Name = call(P, "getName") or "?"
                    local Text = ""
                    pcall(function() Text = P:getAsString(P:getValue()) end)
                    local Norm = call(P, "getNormalizedValue")
                    Lines[#Lines + 1] = string.format("p%d/%d %s = %s (%s)", Page, Index, tostring(Name), tostring(Text),
                        Norm and string.format("%.3f", Norm) or "-")
                    local V = { text = tostring(Text), norm = Norm }
                    Params["p" .. Page .. "/" .. Index] = V
                    if Params[tostring(Name)] == nil then Params[tostring(Name)] = V end
                end
            end
        end
    end)
    return Lines, Params
end

-- the envelope of the Sampler in slot 0 (logs its parameters)
local function samplerEnvelope(Sound, SName)
    local Chain = call(Sound, "getChain")
    local Slots = Chain and call(Chain, "getSlots")
    local Slot = Slots and size(Slots) > 0 and at(Slots, 0)
    local Module = Slot and call(Slot, "getModule")
    if not Module then return nil end
    local Lines, Params = dumpParameters(Module)
    Log("    sampler parameters of " .. SName .. ":")
    for _, L in ipairs(Lines) do Log("      " .. L) end
    local Env = FxMap and FxMap.envelope(Params)
    local Filter = FxMap and FxMap.samplerFilter(Params)
    if Filter then
        Env = Env or {}
        Env.filter = Filter
        local E = Filter.env
        Log(string.format("    filter: type %d %s, %s Hz, res %.2f, drive %.1f dB%s", Filter.type,
            Filter.slope24 and "24 dB" or "12 dB", tostring(Filter.freq), Filter.res or 0, Filter.drive or 0,
            E and string.format(", envelope %+.0f st A %s D %s S %s R %s", E.amount, tostring(E.attack), tostring(E.decay),
                tostring(E.sustain), tostring(E.release)) or ""))
    end
    if Env then
        local T = {}
        for K, V in pairs(Env) do if K ~= "filter" then T[#T + 1] = K .. "=" .. tostring(V) end end
        table.sort(T)
        Log("    envelope: " .. table.concat(T, " "))
    else
        Log("    envelope: not recognised, Live's default")
    end
    return Env
end

-- the effects in Slots from index First on
local Dumped = {}
local function effects(Slots, First, Where, NextState)
    local List = {}
    for i = First, size(Slots) - 1 do
        local Slot = at(Slots, i)
        local Module, Name, ModName, Active = slotInfo(Slot)
        local Key = Collect.FX_PLUGIN_KEYS[Name] or Collect.FX_PLUGIN_KEYS[ModName]
        local Live = Collect.LIVE_FX[Name] or Collect.LIVE_FX[ModName]
        if Key then
            local Entry = NextState(Collect.FX_PLUGIN_KEYS[Name] and Name or ModName)
            List[#List + 1] = { plugin = Key, state = Entry and Entry.state, on = Active }
            Log(string.format("    fx %s: %s%s, state %s", Where, Name, Active and "" or " (bypassed)",
                Entry and Entry.state and (#Entry.state .. " bytes") or "default"))
        elseif Live then
            local Lines, Params = dumpParameters(Module)
            local MName = Collect.LIVE_FX[Name] and Name or ModName
            local Set = FxMap and FxMap.settings(MName, Params) or {}
            List[#List + 1] = { live = Live, on = Active, maschine = Name, set = Set }
            local Converted = {}
            for K, V in pairs(Set) do Converted[#Converted + 1] = K .. "=" .. (type(V) == "number" and string.format("%.4g", V) or tostring(V)) end
            table.sort(Converted)
            Log(string.format("    fx %s: %s -> Live %s%s%s", Where, Name, Live, Active and "" or " (bypassed)",
                #Converted > 0 and (" [" .. table.concat(Converted, " ") .. "]") or " [defaults]"))
            if not Dumped[Name] then
                Dumped[Name] = true
                for _, L in ipairs(Lines) do Log("      " .. L) end
            end
        else
            Log(string.format("    fx %s: %q (%s) has no Live equivalent, skipped", Where, Name, ModName))
        end
    end
    return List
end

-- MIDI note of a sample named like "Pluck Soulful E3.wav" (NI convention: C3 = 60), or nil
-- MiniFreak hardware preset number of a group named "A<n>" (n 1-512, e.g. "A264" or "A264 Lead"), else nil
-- MiniFreak sounds taken with the ARTURIA button of the rename screen (Shared/Pages/Dialogs/TextInputPage.lua):
-- <MINIFREAK_SOUNDS>/<project>/<name>.state, the MiniFreak V plug-in state. A group of that name gets it. The
-- project's own folder first, else the newest of that name in any (the project was saved under another name since).
Collect.MINIFREAK_SOUNDS = "/run/media/mmcblk0p1/Native Instruments/Maschine 3/MiniFreak Sounds"

-- same as TextInputPage.safeName: the capture's file name for a name
function Collect.safeName(Name)
    local S = (Name or ""):gsub('[/\\:%*%?"<>|%c]', "_"):gsub("^%s+", ""):gsub("%s+$", "")
    return S ~= "" and S or "MiniFreak"
end

local function readFile(Path)
    local F = io.open(Path, "rb")
    if not F then return nil end
    local Data = F:read("*a")
    F:close()
    return Data
end

function Collect.minifreakCapture(GroupName, Project)
    local File = Collect.safeName(GroupName) .. ".state"
    local Path = Collect.MINIFREAK_SOUNDS .. "/" .. Collect.safeName(Project or "") .. "/" .. File
    local Data = Project and readFile(Path)
    if not Data then
        Path = nil
        pcall(function()
            local function q(S) return "'" .. S:gsub("'", "'\\''") .. "'" end
            local P = io.popen("ls -t " .. q(Collect.MINIFREAK_SOUNDS) .. "/*/" .. q(File) .. " 2>/dev/null")
            Path = P:read("*l")
            P:close()
        end)
        Data = Path and Path ~= "" and readFile(Path)
    end
    if Data and #Data > 16 then return Data, Path end
    return nil
end

function Collect.minifreakPreset(GroupName)
    local Name = GroupName or ""
    local N = tonumber(Name:match("^A(%d+)$") or Name:match("^A(%d+)%s"))
    return N and N >= 1 and N <= 512 and N or nil
end

function Collect.noteOf(File)
    local Name, Acc, Oct = tostring(File):match("[ _%-]([A-G])([#b]?)(%-?%d)%.%w+$")
    if not Name then return nil end
    local PC = ({ C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11 })[Name] + (Acc == "#" and 1 or Acc == "b" and -1 or 0)
    local N = (tonumber(Oct) + 2) * 12 + PC
    return (N >= 0 and N <= 127) and N or nil
end

local function escape(S) return (S:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end

-- The zones of a multi-sample, from the sample paths in the saved project: every file in the same folder named
-- like Path but with another note. Roots from the names, key ranges split halfway between roots (as Maschine does).
function Collect.multiZones(Data, Path)
    -- the project stores sample paths relative to their library, so match on "<folder>/<name>" and rebuild
    -- the full paths from the focused zone's folder
    local Dir, Folder, Stem, Ext = Path:match("^(.*/)([^/]+)/(.-)[A-G][#b]?%-?%d%.(%w+)$")
    if not Dir or Stem == "" then return nil end
    local Pattern = escape(Folder .. "/" .. Stem) .. "([A-G][#b]?%-?%d)%." .. escape(Ext)
    local Seen, List = {}, {}
    for Note in Data:gmatch(Pattern) do
        local File = Stem .. Note .. "." .. Ext
        local Root = Collect.noteOf(File)
        if Root and not Seen[File] then
            Seen[File] = true
            List[#List + 1] = { path = Dir .. Folder .. "/" .. File, root = Root }
        end
    end
    table.sort(List, function(A, B) return A.root < B.root end)
    for i, Z in ipairs(List) do
        Z.low = i == 1 and 0 or math.ceil((List[i - 1].root + Z.root) / 2)
        Z.high = i == #List and 127 or (math.ceil((Z.root + List[i + 1].root) / 2) - 1)
    end
    return List
end

-- Entries: plugin states from the saved project file (PluginState.parse), or nil; Data: the file's bytes
function Collect.project(LogFn, Entries, Data)
    Collect.setProjectFile(Data)
    Log = LogFn or function() end
    local ProjectName
    pcall(function() ProjectName = App:getProject():getCurrentProjectDisplayName() end)
    local NextState = function() return nil end
    if Entries then
        local Used = {}
        NextState = function(Name)  -- next unused entry with this name, in file order
            for i = 1, #Entries do
                if not Used[i] and Entries[i].name == Name then Used[i] = true return Entries[i] end
            end
        end
    end
    Found = {}
    Dumped = {}
    ProbedEvent = false
    Deadline = os.clock() + Collect.MAX_SECONDS
    local Song = NI.DATA.StateHelper.getFocusSong(App)
    assert(Song, "no song open")

    local Tpb = call(Song, "getTicksPerBeat") or 960
    local Tempo = param(Song, "getTempoParameter") or 120
    local Name = "Maschine Project"
    pcall(function() Name = App:getProject():getCurrentProjectDisplayName() or Name end)
    Log(string.format("project %q, tempo %s, %d ticks per beat", Name, tostring(Tempo), Tpb))

    -- groups and patterns
    local Groups = call(Song, "getGroups")
    local GroupList = {}
    for gi = 0, size(Groups) - 1 do
        local G = at(Groups, gi)
        local Patterns = {}
        local PV = call(G, "getPatterns")
        local N = size(PV)
        if N > 0 and at(PV, 0) then
            for pi = 0, N - 1 do Patterns[#Patterns + 1] = at(PV, pi) end
        else  -- fall back to cell lookup
            for cell = 0, 127 do
                local P = call(PV, "find", cell)
                if P then Patterns[#Patterns + 1] = P end
            end
        end
        GroupList[#GroupList + 1] = { obj = G, patterns = Patterns }
    end

    -- scenes: which pattern of each group plays in which row
    local Rows = {}       -- { name, color, [groupIndex] = pattern index }
    local Scenes = call(Song, "getScenes")
    for si = 0, size(Scenes) - 1 do
        local S = at(Scenes, si)
        local Row = { name = param(S, "getNameParameter") or ("Scene " .. (si + 1)), color = liveColor(param(S, "getColorParameter")) }
        for gi, G in ipairs(GroupList) do
            local P
            pcall(function() P = NI.DATA.SceneAccess.getPattern(S, G.obj) end)
            if P then
                for pi, Q in ipairs(G.patterns) do
                    if Q == P then Row[gi] = pi break end
                end
            end
        end
        Rows[#Rows + 1] = Row
    end
    if #Rows == 0 then  -- no scenes: one row per pattern slot
        local Max = 0
        for _, G in ipairs(GroupList) do Max = math.max(Max, #G.patterns) end
        for pi = 1, Max do
            local Row = { name = "Pattern " .. pi }
            for gi, G in ipairs(GroupList) do if G.patterns[pi] then Row[gi] = pi end end
            Rows[#Rows + 1] = Row
        end
        Log("no scenes found: one scene per pattern")
    end
    -- patterns no scene plays (variations, progressions): extra rows, the n-th unused pattern of each group in row n
    local Extra = {}
    for gi, G in ipairs(GroupList) do
        local Used = {}
        for _, R in ipairs(Rows) do if R[gi] then Used[R[gi]] = true end end
        local n = 0
        for pi = 1, #G.patterns do
            if not Used[pi] then
                n = n + 1
                Extra[n] = Extra[n] or { name = "More patterns " .. n }
                Extra[n][gi] = pi
            end
        end
    end
    for _, R in ipairs(Extra) do Rows[#Rows + 1] = R end
    if #Extra > 0 then Log(string.format("%d extra rows for patterns no scene plays", #Extra)) end
    Log(string.format("%d groups, %d scenes", #GroupList, #Rows))

    local Model = { name = Name, tempo = Tempo, scenes = {}, groups = {} }
    for _, R in ipairs(Rows) do Model.scenes[#Model.scenes + 1] = { name = R.name, color = R.color } end
    local Samples = {}

    for gi, GL in ipairs(GroupList) do
        local G = GL.obj
        local GName = param(G, "getNameParameter")
        if not GName or GName == "" then GName = call(G, "getDisplayName") end
        if not GName or GName == "" then GName = "Group " .. string.char(64 + ((gi - 1) % 26) + 1) .. "1" end
        local GColor = liveColor(param(G, "getColorParameter"))
        local Group = { name = GName, color = GColor, tracks = {}, muted = param(G, "getMuteParameter") == true }
        local GChain = call(G, "getChain")
        local GSlots = GChain and call(GChain, "getSlots")
        Group.fx = GSlots and effects(GSlots, 0, "on group " .. GName, NextState) or {}
        local Drum = { kind = "drums", name = GName:lower():find("kit$") and GName or (GName .. " Kit"), color = GColor, pads = {}, clips = {} }
        Group.object = G

        -- a MiniFreak sound taken with ARTURIA under this group's name (see Collect.minifreakCapture)
        local Capture, CapturePath = Collect.minifreakCapture(GName, ProjectName)
        local CaptureUsed, Played = false, {}

        local Sounds = call(G, "getSounds")
        for si = 0, size(Sounds) - 1 do
            local Sound = at(Sounds, si)
            local SName = param(Sound, "getNameParameter")
            if not SName or SName == "" then SName = call(Sound, "getDisplayName") end
            if not SName or SName == "" then SName = "Sound " .. (si + 1) end
            local SColor = liveColor(param(Sound, "getColorParameter"))
            local BaseKey = param(Sound, "getBaseKeyParameter") or 60
            Log(string.format("  sound: %s / %s", GName, SName))
            local TracksBefore, PadsBefore, PlayedEntry = #Group.tracks, #Drum.pads, nil
            local Kind, InstName, Id = instrument(Sound)
            local First = 1
            if Collect.LIVE_FX[InstName or ""] or Collect.FX_PLUGIN_KEYS[InstName or ""] then
                Kind, First = "empty", 0  -- no instrument: the chain starts with an effect
            end
            local SChain = call(Sound, "getChain")
            local SSlots = SChain and call(SChain, "getSlots")
            local Fx = SSlots and effects(SSlots, First, "on " .. SName, NextState) or {}

            -- notes per scene row
            local Clips, Pitches, Count = {}, {}, 0
            for r, Row in ipairs(Rows) do
                local pi = Row[gi]
                local P = pi and GL.patterns[pi]
                if P then
                    Log(string.format("  searching notes: %s / %s, pattern %d", GName, SName, pi))
                    local Notes, Len, Start = patternNotes(P, Sound, Tpb)
                    if #Notes > 0 then
                        Clips[r] = { name = param(P, "getNameParameter") or "", length = Len / Tpb, notes = Notes,
                                     ccs = Collect.clipControllers(Notes, Start, Len, Tpb, string.format("pattern %d", pi)) }
                        for _, N in ipairs(Notes) do Pitches[N.key] = true; Count = Count + 1 end
                    end
                end
            end
            local Distinct = 0
            for _ in pairs(Pitches) do Distinct = Distinct + 1 end

            if Kind ~= "empty" or Count > 0 then
                Log(string.format("  %s / %s: %s %q (%s), %d notes in %d pitches", GName, SName, Kind, InstName or "", Id or "", Count, Distinct))
            end
            if Capture and Count > 0 and Kind ~= "empty" then
                -- the sound may send its notes to the MiniFreak and play its sampled recording at the same time
                local Path = Kind == "sampler" and Collect.samplerZone(Sound) or nil
                PlayedEntry = { name = SName, clips = Clips, count = Count, color = SColor, tracks = {}, pads = {},
                                        recording = type(Path) == "string" and Path:find("/Recordings/", 1, true) ~= nil }
                Played[#Played + 1] = PlayedEntry
            end

            if Kind == "sampler" then
                local Path, Zones = Collect.samplerZone(Sound)
                local Multi = Path and Zones and Zones > 1 and ProjectData and Collect.multiZones(ProjectData, Path)
                if Multi and #Multi > 1 then  -- multi-sample: Live Sampler, one part per zone
                    local List = {}
                    for _, Z in ipairs(Multi) do
                        Samples[#Samples + 1] = { src = Z.path, name = Z.path:match("([^/]+)$") }
                        List[#List + 1] = { sample_ref = Samples[#Samples], root = Z.root, low = Z.low, high = Z.high }
                    end
                    Log(string.format("    multi-sample: %d zones (Maschine reports %d)", #List, Zones))
                    Group.tracks[#Group.tracks + 1] = { kind = "sampler", name = SName, color = SColor, zones = List, clips = Clips, fx = Fx,
                                                        envelope = samplerEnvelope(Sound, SName) }
                elseif Path then
                    local File = Path:match("([^/\\]+)$") or ("sample" .. si .. ".wav")
                    Samples[#Samples + 1] = { src = Path, name = File }
                    local SampleRef = Samples[#Samples]
                    if Zones and Zones > 1 then Log("    multi-zone sampler: zones not found in the project file, only the first is exported") end
                    if Distinct > 1 or (Zones and Zones > 1) then  -- played melodically: its own Simpler track
                        local Root = Collect.noteOf(File) or BaseKey
                        Group.tracks[#Group.tracks + 1] = { kind = "simpler", name = SName, color = SColor, root_key = Root, sample_ref = SampleRef, clips = Clips, fx = Fx,
                                                            envelope = samplerEnvelope(Sound, SName) }
                    else
                        local Note = 36 + si
                        Drum.pads[#Drum.pads + 1] = { name = SName, note = Note, color = SColor, root_key = 60, sample_ref = SampleRef, fx = Fx,
                                                      clips = Clips, render = { group = G, sound = Sound, name = SName },
                                                      muted = param(Sound, "getMuteParameter") == true }
                        for r, C in pairs(Clips) do
                            Drum.clips[r] = Drum.clips[r] or { name = C.name, length = C.length, notes = {} }
                            Drum.clips[r].length = math.max(Drum.clips[r].length, C.length)
                            for _, N in ipairs(C.notes) do
                                table.insert(Drum.clips[r].notes, { key = Note, time = N.time, duration = N.duration, velocity = N.velocity })
                            end
                        end
                    end
                else
                    Log("    sampler without a sample file: skipped")
                end
            elseif Collect.PLUGIN_KEYS[InstName or ""] then
                local Key = Collect.PLUGIN_KEYS[InstName]
                local Entry = NextState(InstName)
                local State = Entry and Entry.state
                Log(string.format("    %s state: %s", InstName, State and (#State .. " bytes from the project file") or "not found, using the default"))
                if Key == "reaktor6" and not State then
                    Group.tracks[#Group.tracks + 1] = { kind = "monark", name = SName, color = SColor, clips = Clips, fx = Fx }
                else
                    Group.tracks[#Group.tracks + 1] = { kind = "plugin", plugin = Key, state = State, name = SName, color = SColor, clips = Clips, fx = Fx }
                end
            elseif Kind ~= "empty" then
                local Label = (InstName and InstName ~= "") and InstName or Kind
                Group.tracks[#Group.tracks + 1] = { kind = "midi", name = SName .. " [" .. Label .. "]", color = SColor, clips = Clips, fx = Fx }
            elseif Count > 0 and Capture then
                -- MIDI for the MiniFreak, whose sound was taken with ARTURIA under this group's name
                Log(string.format("    MiniFreak sound from %s (%d bytes): MiniFreak V track", CapturePath, #Capture))
                Group.tracks[#Group.tracks + 1] = { kind = "plugin", plugin = "minifreak", state = Capture, name = GName, color = SColor, clips = Clips, fx = Fx }
                CaptureUsed = true
            elseif Count > 0 and Collect.minifreakPreset(GName) then
                -- group "A<n>": the sound plays the MiniFreak hardware preset n; in Live it gets MiniFreak V, and the
                -- Mac names the track after preset n from the user's hardware backup (tools/mac-app/name_minifreak_presets.py)
                Log(string.format("    MiniFreak preset %d: MiniFreak V track", Collect.minifreakPreset(GName)))
                Group.tracks[#Group.tracks + 1] = { kind = "plugin", plugin = "minifreak", name = GName, color = SColor, clips = Clips, fx = Fx }
            elseif Count > 0 then
                Group.tracks[#Group.tracks + 1] = { kind = "midi", name = SName .. " [no instrument]", color = SColor, clips = Clips, fx = Fx }
            end
            -- what to render for this sound's audio track
            if #Group.tracks > TracksBefore then
                local T = Group.tracks[#Group.tracks]
                T.render = { group = G, sound = Sound, name = SName, loop = (InstName == "Audio") }
                T.muted = param(Sound, "getMuteParameter") == true
            end
            if PlayedEntry then  -- what this sound became, in case its notes turn out to be the MiniFreak's
                for i = TracksBefore + 1, #Group.tracks do PlayedEntry.tracks[#PlayedEntry.tracks + 1] = Group.tracks[i] end
                for i = PadsBefore + 1, #Drum.pads do PlayedEntry.pads[#PlayedEntry.pads + 1] = Drum.pads[i] end
            end
        end

        -- captured MiniFreak sound but no MIDI-only sound: the notes are on a sound that also plays something (usually
        -- the recording of the MiniFreak sampled into it); its notes drive MiniFreak V too. A sound playing a
        -- recording first, else the one with the most notes.
        if Capture and not CaptureUsed and #Played > 0 then
            table.sort(Played, function(A, B)
                if A.recording ~= B.recording then return A.recording end
                return A.count > B.count
            end)
            local P = Played[1]
            Log(string.format("    MiniFreak sound from %s (%d bytes): MiniFreak V track with the notes of %s", CapturePath, #Capture, P.name))
            Group.tracks[#Group.tracks + 1] = { kind = "plugin", plugin = "minifreak", state = Capture, name = GName, color = P.color, clips = P.clips, fx = {} }
            -- that sound's own track would replay the sampled recording transposed by every MiniFreak note (out of
            -- tune): drop it, with its render; the recording itself is exported by the sound that plays it as audio
            local function without(List, Drop)
                local Out = {}
                for _, X in ipairs(List) do
                    local Keep = true
                    for _, D in ipairs(Drop) do if X == D then Keep = false end end
                    if Keep then Out[#Out + 1] = X end
                end
                return Out
            end
            if not P.recording then P.tracks, P.pads = {}, {} end  -- a real instrument: keep it
            Group.tracks = without(Group.tracks, P.tracks)
            Drum.pads = without(Drum.pads, P.pads)
            for _, Pad in ipairs(P.pads) do
                for _, C in pairs(Drum.clips) do
                    local Notes = {}
                    for _, N in ipairs(C.notes) do if N.key ~= Pad.note then Notes[#Notes + 1] = N end end
                    C.notes = Notes
                end
            end
            for r, C in pairs(Drum.clips) do if #C.notes == 0 then Drum.clips[r] = nil end end
            if #P.tracks + #P.pads > 0 then
                Log(string.format("    %s: its own track left out (it would replay the recording at the MiniFreak notes' pitches)", P.name))
            end
        end

        if #Drum.pads > 0 then table.insert(Group.tracks, 1, Drum) end
        if #Group.tracks > 0 then
            Model.groups[#Model.groups + 1] = Group
        else
            Log("  group " .. GName .. " has nothing to export")
        end
    end

    return Model, Samples
end

return Collect
