------------------------------------------------------------------------------------------------------------------------
-- Export to Ableton: writes "<SD>/Ableton Exports/<Project> Project/<Project>.als" with the samples in "Samples/",
-- and export-log.txt next to it. Called from the File page (FilePageMK3.lua).
------------------------------------------------------------------------------------------------------------------------

local Import = require "Scripts/Shared/AbletonExport/Import"
local Als = Import("Als")
local AudioInfo = Import("AudioInfo")
local Collect = Import("Collect")
local PluginState = Import("PluginState")

local Export = {}

Export.SD_ROOT = "/run/media/mmcblk0p1"
Export.FOLDER = "Ableton Exports"
Export.VERSION = "0.1"

------------------------------------------------------------------------------------------------------------------------

local function exists(Path)
    local F = io.open(Path, "rb")
    if F then F:close() return true end
    return false
end

local function writable(Dir)
    local Test = Dir .. "/.ableton-export-test"
    local F = io.open(Test, "wb")
    if not F then return false end
    F:close()
    pcall(os.remove, Test)
    return true
end

local function mkdir(Dir)
    if writable(Dir) then return true end
    local Ok = pcall(function() os.execute('mkdir -p "' .. Dir:gsub('"', '\\"') .. '"') end)
    return Ok and writable(Dir)
end

local function copy(Src, Dst)
    local I, Err = io.open(Src, "rb")
    if not I then return nil, Err end
    local O, Err2 = io.open(Dst, "wb")
    if not O then I:close() return nil, Err2 end
    while true do
        local Block = I:read(1 << 20)
        if not Block then break end
        O:write(Block)
    end
    I:close()
    O:close()
    return true
end

local function safeName(S)
    S = tostring(S or ""):gsub('[/\\:%*%?"<>|%c]', "_"):gsub("^%s+", ""):gsub("%s+$", "")
    return S ~= "" and S or "Maschine Project"
end

local templateDir
function templateDir()
    local Candidates = {}
    local Ok, Info = pcall(function() return debug.getinfo(templateDir, "S") end)
    local Source = Ok and Info and Info.source or ""
    local Here = Source:match("^@(.*)/[^/]*$")
    if Here then Candidates[#Candidates + 1] = Here .. "/templates" end
    for _, V in ipairs({ "3.7.3", "3.7", "3" }) do
        Candidates[#Candidates + 1] = Export.SD_ROOT .. "/Native Instruments/Maschine Resources/Custom/" .. V
            .. "/Scripts/Shared/AbletonExport/templates"
    end
    for _, D in ipairs(Candidates) do
        if exists(D .. "/liveset.xml") then return D end
    end
    return nil, "templates not found in: " .. table.concat(Candidates, ", ")
end

------------------------------------------------------------------------------------------------------------------------

-- Returns ok, short message for the screen, full path of the .als (or nil)
-- the pattern name a group plays in a scene (from any of its clips): audio-loop sounds have no clip of their own
local function groupPattern(G, Scene)
    for _, T in ipairs(G.tracks) do
        local C = T.clips and T.clips[Scene]
        if C and C.name and C.name ~= "" then return C.name, C.length end
    end
end

-- Folders searched for renders, in order: the project's export folder, then Maschine's audio export folder
Export.RENDER_DIRS = { "", "/Native Instruments/Maschine 3/Exports" }

local function tempoText(Tempo)
    local T = tonumber(Tempo) or 120
    if math.abs(T - math.floor(T + 0.5)) < 0.001 then return tostring(math.floor(T + 0.5)) end
    return string.format("%.2f", T):gsub("0+$", "")
end

-- Maschine's per-sound export files "<NNN> <Scene> - <Group> - <Sound>.wav" in Dir, as
-- { ["<scene index>|<group>|<sound>"] = path }. The numbers run through all files, so they are tried in order.
function Export.findStems(Model, Dir, Log)
    local Keys = {}
    for Si, S in ipairs(Model.scenes or {}) do
        for _, G in ipairs(Model.groups or {}) do
            local function add(Name)
                Keys[#Keys + 1] = { key = Si .. "|" .. G.name .. "|" .. Name, file = (S.name or "") .. " - " .. G.name .. " - " .. Name .. ".wav" }
            end
            for _, T in ipairs(G.tracks) do
                if T.kind == "drums" then
                    for _, Pad in ipairs(T.pads or {}) do if Pad.render then add(Pad.render.name) end end
                elseif T.render then
                    add(T.render.name)
                end
            end
        end
    end
    local Found, Count, Misses = {}, 0, 0
    for N = 1, 999 do
        local Prefix = string.format("%03d ", N)
        local Hit = false
        for _, K in ipairs(Keys) do
            if not Found[K.key] and exists(Dir .. "/" .. Prefix .. K.file) then
                Found[K.key] = Dir .. "/" .. Prefix .. K.file
                Count, Hit = Count + 1, true
                break
            end
        end
        Misses = Hit and 0 or Misses + 1
        if Misses >= 20 then break end
    end
    Log(string.format("  %d sound files found in %s", Count, Dir))
    return Found
end

-- Finds "<Sound> - <Pattern> - <tempo>.wav" (or "..._Bounce.wav") for the clips of every track (drum kits: of every
-- pad) and adds an audio track with those files right under it. Returns the number of clips found.
function Export.attachRenders(Model, OutDir, Flat, Log, Stems)
    local Found = 0
    local Tempo = tempoText(Model.tempo)
    local RenderDir = Flat and OutDir or (OutDir .. "/Samples/Rendered")
    local Made = false

    local function find(Base, Pattern, GroupName, Scene)
        if Stems then
            local Path = Stems[Scene .. "|" .. GroupName .. "|" .. Base]
            if Path then return Path, Path:match("([^/]+)%.wav$") end
            return nil
        end
        local Stem = Base .. " - " .. (Pattern or "") .. " - " .. Tempo
        for _, Dir in ipairs(Export.RENDER_DIRS) do
            local Folder = Dir == "" and OutDir or (Export.SD_ROOT .. Dir)
            for _, Suffix in ipairs({ ".wav", "_Bounce.wav" }) do
                local Src = Folder .. "/" .. Stem .. Suffix
                if exists(Src) then return Src, Stem end
            end
        end
    end

    -- audio track for Base from the clips it should have (scene -> { name, length }), or nil when nothing was rendered
    local function audioTrack(Base, Wanted, Color, Loop, GroupName, Muted)
        local Clips, Any = {}, false
        for Scene, C in pairs(Wanted) do
            local Src, Stem = find(Base, C.name, GroupName, Scene)
            if Src then
                if not Made and not Flat then mkdir(RenderDir); Made = true end
                local File = safeName(Stem) .. ".wav"
                local Dst = RenderDir .. "/" .. File
                local Ok = Src == Dst or copy(Src, Dst)
                local Info = Ok and AudioInfo.read(Dst)
                if Info then
                    local Length = C.length
                    if Stems then  -- the scene's length, snapped to a sixteenth when it is that close
                        Length = Info.frames / Info.rate * (Model.tempo or 120) / 60
                        local Snapped = math.floor(Length * 4 + 0.5) / 4
                        if math.abs(Length - Snapped) < 0.01 then Length = Snapped end
                    end
                    Clips[Scene] = { name = C.name, length = Length, sample = {
                        rel = Flat and File or ("Samples/Rendered/" .. File), abs = Dst,
                        frames = Info.frames, rate = Info.rate, size = Info.size } }
                    Any = true
                    Found = Found + 1
                    Log("  rendered: " .. Src)
                else
                    Log("  render unreadable: " .. Src)
                end
            end
        end
        if not Any then return nil end
        -- the render already contains the sound's effects, so the audio track gets none
        return { kind = "audio", name = Base .. (Loop and "" or " (audio)"), color = Color, clips = Clips,
                 active = Loop or Export.AUDIO_ACTIVE, muted = Muted }
    end

    for _, G in ipairs(Model.groups or {}) do
        local NewTracks = {}
        for _, T in ipairs(G.tracks) do
            NewTracks[#NewTracks + 1] = T
            if T.kind == "drums" then
                for _, Pad in ipairs(T.pads or {}) do
                    local A = Pad.render and audioTrack(Pad.render.name, Pad.clips or {}, Pad.color or T.color, false, G.name, Pad.muted)
                    if A then NewTracks[#NewTracks + 1] = A end
                end
            else
                local Base = (T.render and T.render.name) or (T.name or ""):gsub("%s*%[.-%]$", "")
                local Loop = T.render and T.render.loop
                local Wanted = {}
                for Scene, C in pairs(T.clips or {}) do Wanted[Scene] = C end
                if Loop then
                    for Scene = 1, #(Model.scenes or {}) do
                        if not Wanted[Scene] then
                            local PName, PLen = groupPattern(G, Scene)
                            if PName then Wanted[Scene] = { name = PName, length = PLen } end
                        end
                    end
                end
                local A = audioTrack(Base, Wanted, T.color, Loop, G.name, T.muted)
                if A then
                    if Loop then NewTracks[#NewTracks] = A else NewTracks[#NewTracks + 1] = A end  -- loops replace their stand-in
                end
            end
        end
        G.tracks = NewTracks
    end
    return Found
end

-- Audio tracks start deactivated (the MIDI track plays); set true to start with the audio playing instead
Export.AUDIO_ACTIVE = false

-- Render every sound with Maschine's audio export during the Ableton export (File page only)
Export.RENDER_AUDIO = true

-- Logs Maschine's audio export options with their possible values (for rendering sounds automatically later)
function Export.logAudioExportOptions(Log)
    local Options = App:getAudioExportOptions()
    if not Options then return end
    for _, Getter in ipairs({ "getOutputSourceParameter", "getOutputRangeParameter", "getSceneScopeParameter",
                              "getSamplerateParameter", "getFileTypeParameter", "getBitDepthParameter",
                              "getLoopOptimizeParameter", "getNormalizeParameter", "getSplitBySectionParameter" }) do
        local P = Options[Getter] and Options[Getter](Options)
        if P then
            local V = P:getValue()
            local Names = {}
            local Min = P.getMin and tonumber(P:getMin())
            local Max = P.getMax and tonumber(P:getMax())
            if type(V) == "number" and Min and Max and Max - Min <= 8 and math.floor(Min) == Min then
                for i = Min, Max do  -- only values inside the parameter's own range
                    local Ok, S = pcall(function() return P:getAsString(i) end)
                    Names[#Names + 1] = i .. "=" .. tostring(Ok and S or "?")
                end
            else
                Names[1] = "range " .. tostring(Min) .. ".." .. tostring(Max)
            end
            Log(string.format("export option %s: %s (%s) | %s", Getter, tostring(V), tostring(P:getAsString(V)), table.concat(Names, " ")))
        end
    end
end

-- The export runs in up to three steps so the hardware screen can show progress and renders can finish in between:
--   Job = Export.begin()         read the project, copy samples                (Job.failed on error)
--   Export.renderItems(Job)      what Maschine should render for audio tracks  (driven by Render.lua)
--   Export.complete(Job)         attach renders, write the Live set            -> Ok, Message, AlsPath
-- Export.run() does begin + complete without rendering.
function Export.begin()
    -- the log goes to the card line by line, so it survives a crash
    local Lines = {}
    local Root = Export.SD_ROOT .. "/" .. Export.FOLDER
    mkdir(Root)
    local Stream = io.open(Root .. "/export-log.txt", "w") or io.open(Export.SD_ROOT .. "/ableton-export-log.txt", "w")
    local T0 = os.clock()
    local function Log(S)
        local Line = os.date("%H:%M:%S ") .. string.format("%6.2fs ", os.clock() - T0) .. tostring(S)
        Lines[#Lines + 1] = Line
        if Stream then Stream:write(Line, "\n") Stream:flush() end
    end
    Collect._loggedByNote = false
    Log("Maschine Ableton Export " .. Export.VERSION)

    local Job = { Log = Log }
    local OutDir, LogPath
    function Job.finish(Ok, Msg)
        Log(Msg)
        local Text = table.concat(Lines, "\n") .. "\n"
        if Stream then Stream:close() end
        if LogPath then
            local F = io.open(LogPath, "w")
            if F then F:write(Text) F:close() end
        end
        return Ok, Msg, Job.AlsPath
    end

    local Ok, Result = xpcall(function()
        local Dir, Err = templateDir()
        if not Dir then error(Err) end
        Als.TEMPLATE_DIR = Dir
        Log("templates: " .. Dir)

        -- plugin states come from the saved project file
        local Entries, ProjectData
        local ProjectName = "Maschine Project"
        pcall(function() ProjectName = App:getProject():getCurrentProjectDisplayName() or ProjectName end)
        local Candidates = {}
        pcall(function()
            local Recent = NI.APP.getRecentFilenameAt(0)
            if type(Recent) == "string" and Recent:find("/") and Recent:find("%.mxprj$") then Candidates[#Candidates + 1] = Recent end
        end)
        Candidates[#Candidates + 1] = Export.SD_ROOT .. "/Native Instruments/Maschine 3/Projects/" .. ProjectName .. ".mxprj"
        for _, P in ipairs(Candidates) do
            local E, Data
            if exists(P) then E, Data = PluginState.read(P) end
            if E then
                Entries, ProjectData = E, Data
                local WithState = 0
                for _, X in ipairs(E) do if X.state then WithState = WithState + 1 end end
                Log(string.format("project file: %s (%d plugins, %d with state)", P, #E, WithState))
                break
            end
        end
        if not Entries then Log("project file not found (" .. table.concat(Candidates, ", ") .. "): plugins get default sounds") end

        local Model, Samples = Collect.project(Log, Entries, ProjectData)
        local Name = safeName(Model.name)

        -- where to write
        local Project = Root .. "/" .. Name .. " Project"
        local Flat = false
        if mkdir(Project .. "/Samples") then
            OutDir = Project
        elseif mkdir(Root) or writable(Root) then
            OutDir, Flat = Root, true
        else
            OutDir, Flat = Export.SD_ROOT, true
        end
        LogPath = OutDir .. "/" .. (Flat and (Name .. " export-log.txt") or "export-log.txt")
        Log("output: " .. OutDir .. (Flat and " (flat: no sub folders possible)" or ""))

        -- samples
        local Used = {}
        local Copied, Failed = 0, 0
        for _, S in ipairs(Samples) do
            local Base = S.name
            local Stem, Ext = Base:match("^(.*)(%.[^.]+)$")
            local File, n = Base, 1
            while Used[File] and Used[File] ~= S.src do
                n = n + 1
                File = (Stem or Base) .. " " .. n .. (Ext or "")
            end
            local Rel = Flat and (Name .. " - " .. File) or ("Samples/" .. File)
            local Dst = OutDir .. "/" .. Rel
            local Done = Used[File] == S.src
            if not Done then
                local CopyOk, CopyErr = copy(S.src, Dst)
                if not CopyOk then
                    Log("  sample copy failed: " .. S.src .. ": " .. tostring(CopyErr))
                    Failed = Failed + 1
                    goto continue
                end
                Used[File] = S.src
                Copied = Copied + 1
            end
            do
                local Info, InfoErr = AudioInfo.read(Dst)
                if not Info then
                    Log("  sample unreadable: " .. Dst .. ": " .. tostring(InfoErr))
                    Failed = Failed + 1
                else
                    S.rel, S.abs, S.frames, S.rate, S.size = Rel, Dst, Info.frames, Info.rate, Info.size
                end
            end
            ::continue::
        end
        Log(string.format("samples: %d copied, %d failed", Copied, Failed))

        -- attach resolved samples; drop pads whose sample failed
        for _, G in ipairs(Model.groups) do
            for ti = #G.tracks, 1, -1 do
                local T = G.tracks[ti]
                if T.pads then
                    for pi = #T.pads, 1, -1 do
                        local R = T.pads[pi].sample_ref
                        if R and R.frames then T.pads[pi].sample = R else table.remove(T.pads, pi) end
                    end
                elseif T.zones then
                    for zi = #T.zones, 1, -1 do
                        local R = T.zones[zi].sample_ref
                        if R and R.frames then T.zones[zi].sample = R else table.remove(T.zones, zi) end
                    end
                    if #T.zones == 0 then T.kind = "midi"; T.name = T.name .. " [samples missing]" end
                elseif T.sample_ref then
                    if T.sample_ref.frames then T.sample = T.sample_ref else T.kind = "midi"; T.name = T.name .. " [sample missing]" end
                end
            end
        end
        Job.Model, Job.Name, Job.OutDir, Job.Flat, Job.Copied = Model, Name, OutDir, Flat, Copied
        Job.ProjectName = ProjectName
    end, debug.traceback)

    if not Ok then
        Job.failed = true
        Job.result = { Job.finish(false, "Export failed: " .. tostring(Result)) }
    end
    return Job
end

-- What to render: one item per track with a clip in the focused scene (kits render as their group).
-- Only the scene that is focused on the Maschine is rendered (the audio export renders the loop).
function Export.renderItems(Job)
    local Items = {}
    local Tempo = tempoText(Job.Model.tempo)
    local Scene = Job.Model.focus_scene or 1
    for _, G in ipairs(Job.Model.groups) do
        for _, T in ipairs(G.tracks) do
            local Renders = {}
            if T.kind == "drums" then
                for _, Pad in ipairs(T.pads or {}) do  -- every drum sound with notes on its own
                    local C = Pad.clips and Pad.clips[Scene]
                    if Pad.render and C then Renders[#Renders + 1] = { R = Pad.render, pattern = C.name } end
                end
            elseif T.render then
                local C = T.clips and T.clips[Scene]
                local Pattern = C and C.name or (T.render.loop and groupPattern(G, Scene))
                if Pattern then Renders[#Renders + 1] = { R = T.render, pattern = Pattern } end
            end
            for _, X in ipairs(Renders) do
                Items[#Items + 1] = { group = X.R.group, sound = X.R.sound, name = X.R.name, pattern = X.pattern,
                                      tempo = Tempo, dir = Export.SD_ROOT .. Export.RENDER_DIRS[2], track = X.R.name }
            end
        end
    end
    return Items
end

-- groups and sounds that are muted on the Maschine (they would render as silence): { object, name }
function Export.mutedObjects(Job)
    local List = {}
    for _, G in ipairs(Job.Model.groups) do
        if G.muted and G.object then List[#List + 1] = { object = G.object, name = G.name } end
        for _, T in ipairs(G.tracks) do
            if T.muted and T.render then List[#List + 1] = { object = T.render.sound, name = T.render.name } end
            for _, Pad in ipairs(T.pads or {}) do
                if Pad.muted and Pad.render then List[#List + 1] = { object = Pad.render.sound, name = Pad.render.name } end
            end
        end
    end
    return List
end

function Export.complete(Job)
    if Job.failed then return (table.unpack or unpack)(Job.result) end
    local Log = Job.Log
    local Ok, Result = xpcall(function()
        local Model, Name, OutDir, Flat = Job.Model, Job.Name, Job.OutDir, Job.Flat
        -- rendered audio of sounds (Maschine audio export): an audio track under the MIDI track
        if not Flat then os.execute(string.format("rm -rf %q", OutDir .. "/Samples/Rendered")) end  -- no leftovers
        local Stems = Job.StemDir and Export.findStems(Model, Job.StemDir, Log) or nil
        local Rendered = Export.attachRenders(Model, OutDir, Flat, Log, Stems)
        if Rendered > 0 then Log(string.format("rendered audio: %d clips on audio tracks", Rendered)) end

        Job.AlsPath = OutDir .. "/" .. Name .. (Flat and " (Ableton).als" or ".als")
        local Bytes, WErr = Als.write(Model, Job.AlsPath)
        if not Bytes then error("cannot write " .. Job.AlsPath .. ": " .. tostring(WErr)) end
        local Tracks = 0
        for _, G in ipairs(Model.groups) do Tracks = Tracks + #G.tracks end
        return string.format("%d groups, %d tracks, %d scenes, %d samples%s", #Model.groups, Tracks, #Model.scenes,
            Job.Copied, Rendered > 0 and (", " .. Rendered .. " rendered") or "")
    end, debug.traceback)
    if Ok then return Job.finish(true, "Exported: " .. Result) end
    Job.AlsPath = nil
    return Job.finish(false, "Export failed: " .. tostring(Result))
end

function Export.run()
    return Export.complete(Export.begin())
end

return Export
