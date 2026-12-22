------------------------------------------------------------------------------------------------------------------------
-- Builds an Ableton Live 12 set (.als) from a plain Lua model, using the XML templates
-- made by tools/build_templates.py from the reference set.
--
-- Model:
-- {
--   name = "My Song", tempo = 120,
--   scenes = { { name = "Intro", color = -1 }, ... },
--   groups = {
--     { name = "Drums", color = 19,
--       tracks = {
--         { kind = "drums", name = "Drums", color = 19,
--           pads = { { name = "Kick", note = 36, color = 19, root_key = 60,
--                      sample = { rel = "Samples/Kick.wav", abs = "...", frames = 1000, rate = 44100, size = 2044 } } },
--           clips = { [1] = { name = "Verse", length = 4, notes = { { key = 36, time = 0, duration = 0.25, velocity = 100 } } } } },
--         { kind = "plugin", plugin = "massive" | "fm8" | "reaktor6" | "minifreak", state = <binary plugin state or nil>, ... },
--         any track, drum pad or group: fx = { { live = "Compressor2", on = true },
--                                            { plugin = "raum", state = <binary or nil>, on = true }, ... }
--         { kind = "massive" | "massive_vst" | "monark" | "simpler" | "midi", name = "...", color = 37,
--           -- "midi": a plugin Ableton lacks; gets Live's Drift as a stand-in (empty = true for none)
--           sample = {...}, root_key = 60,     -- simpler only
--           zones = { { sample = {...}, root = 60, low = 0, high = 61 }, ... },   -- kind "sampler" (multi-sample)
--           clips = { ... } },
--       } },
--   },
-- }
------------------------------------------------------------------------------------------------------------------------

local Import = (function()
    for _, P in ipairs({ "Scripts/Shared/AbletonExport/Import", "AbletonExport.Import" }) do
        local Ok, M = pcall(require, P)
        if Ok then return M end
    end
end)()
local Gzip = Import("Gzip")

local Als = {}

Als.TEMPLATE_DIR = nil  -- set by the caller: folder holding the templates/*.xml files

local Cache = {}

local function template(Name, Ext)
    local Key = Name .. (Ext or ".xml")
    if not Cache[Key] then
        local Path = Als.TEMPLATE_DIR .. "/" .. Key
        local F = assert(io.open(Path, "rb"), "template missing: " .. Path)
        Cache[Key] = F:read("a")
        F:close()
    end
    return Cache[Key]
end

-- binary string -> Live's <Buffer> text: uppercase hex, 80 characters a line
function Als.hex(Bin)
    local Lines = {}
    for i = 1, #Bin, 40 do
        Lines[#Lines + 1] = (Bin:sub(i, i + 39):gsub(".", function(C) return string.format("%02X", C:byte()) end))
    end
    return table.concat(Lines, "\n")
end

Als.PLUGINS = { massive = true, fm8 = true, reaktor6 = true, minifreak = true }  -- track_plugin_<key>.xml + buffer_<key>.hex

function Als.escape(S)
    return (tostring(S):gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" })
                       :gsub("[%z\1-\8\11\12\14-\31]", ""))
end

local function num(X)
    if math.type and math.type(X) == "integer" then return tostring(X) end
    local S = string.format("%.10f", X):gsub("0+$", ""):gsub("%.$", "")
    return S
end

------------------------------------------------------------------------------------------------------------------------
-- Writer state: the set-wide id counter (*Target, ControllerTargets.N, Pointee share one id space)

local Writer = {}
Writer.__index = Writer

local function isGlobalIdTag(Tag)
    return Tag == "Pointee" or Tag:sub(-6) == "Target" or Tag:match("^ControllerTargets%.%d+$") ~= nil
end

-- Gives every set-wide id in a freshly read template a new number, and points the
-- template's own references to them (<PointeeId Value="..."> in automation envelopes) at the new ids.
function Writer:renumber(Text)
    local Map = {}
    Text = Text:gsub('<([%w%.]+) Id="(%d+)"', function(Tag, Id)
        if isGlobalIdTag(Tag) then
            self.NextId = self.NextId + 1
            Map[Id] = self.NextId
            return '<' .. Tag .. ' Id="' .. self.NextId .. '"'
        end
    end)
    return (Text:gsub('<PointeeId Value="(%d+)"', function(Id)
        if Map[Id] then return '<PointeeId Value="' .. Map[Id] .. '"' end
    end))
end

-- Fills {{KEY}} placeholders. Values are inserted as given: escape text values yourself.
function Writer:fill(Name, Vars)
    local Text = self:renumber(template(Name))
    return (Text:gsub("{{([%u%d_]+)}}", function(Key)
        local V = Vars[Key]
        if V == nil then error("template " .. Name .. ": no value for {{" .. Key .. "}}") end
        return tostring(V)
    end))
end

------------------------------------------------------------------------------------------------------------------------

function Writer:clip(Clip, Color, Loop)
    local ByKey = {}
    local Keys = {}
    for _, N in ipairs(Clip.notes or {}) do
        if not ByKey[N.key] then
            ByKey[N.key] = {}
            Keys[#Keys + 1] = N.key
        end
        table.insert(ByKey[N.key], N)
    end
    table.sort(Keys)
    local NoteId = 0
    local KeyTracks = {}
    for i, Key in ipairs(Keys) do
        local Notes = ByKey[Key]
        table.sort(Notes, function(A, B) return A.time < B.time end)
        local Parts = {}
        for _, N in ipairs(Notes) do
            NoteId = NoteId + 1
            Parts[#Parts + 1] = self:fill("note", {
                TIME = num(N.time), DURATION = num(math.max(N.duration, 1 / 128)),
                VELOCITY = num(math.max(1, math.min(127, N.velocity or 100))), NOTE_ID = NoteId,
            })
        end
        KeyTracks[#KeyTracks + 1] = self:fill("keytrack", {
            KEYTRACK_ID = i - 1, NOTES = table.concat(Parts), KEY = Key,
        })
    end
    local Text = self:fill("clip_midi", {
        CLIP_ID = 0, TIME = 0, LENGTH = num(Clip.length or 4), LOOP_ON = Loop and "true" or "false",
        NAME = Als.escape(Clip.name or ""), COLOR = Clip.color or Color,
        KEYTRACKS = table.concat(KeyTracks), NEXT_NOTE_ID = NoteId + 1,
    })
    local Env = Als.ccEnvelopes(Clip.ccs)
    if Env == "" then return Text end
    return (Text:gsub("<Envelopes><Envelopes /></Envelopes>", function() return "<Envelopes><Envelopes>" .. Env .. "</Envelopes></Envelopes>" end, 1))
end

-- Live's MIDI controller targets of a track: <ControllerTargets.N>, 0 = pitch bend, 1 = channel pressure, CC n = n + 2
function Als.controllerTarget(Cc) return Cc + 2 end
local CC_MARK = "@@CC_TARGET_%d@@"

-- Clip envelopes for recorded controller events Ccs = { { time (beats), cc, value 0-127 } }, one per CC number,
-- stepped as Live records them (old value up to the event, new value from it). Their targets are placeholders the
-- track fills in (Als.resolveControllers), as the ids exist only once the track is written.
function Als.ccEnvelopes(Ccs)
    if not Ccs or #Ccs == 0 then return "" end
    local ByCc, Order = {}, {}
    for _, C in ipairs(Ccs) do
        if not ByCc[C[2]] then ByCc[C[2]] = {}; Order[#Order + 1] = C[2] end
        table.insert(ByCc[C[2]], C)
    end
    table.sort(Order)
    local Out = {}
    for i, Cc in ipairs(Order) do
        local List = ByCc[Cc]
        table.sort(List, function(A, B) return A[1] < B[1] end)
        local Ev, Id, Prev = {}, 0, List[1][3]
        local function add(T, V)
            Ev[#Ev + 1] = string.format('<FloatEvent Id="%d" Time="%s" Value="%d" />', Id, T, V)
            Id = Id + 1
        end
        add("-63072000", Prev)
        for _, C in ipairs(List) do
            if C[3] ~= Prev then
                add(num(C[1]), Prev)
                add(num(C[1]), C[3])
                Prev = C[3]
            end
        end
        Out[#Out + 1] = string.format('<ClipEnvelope Id="%d"><EnvelopeTarget><PointeeId Value="%s" /></EnvelopeTarget>'
            .. '<Automation><Events>%s</Events><AutomationTransformViewState><IsTransformPending Value="false" />'
            .. '<TimeAndValueTransforms /></AutomationTransformViewState></Automation><LoopSlot><Value /></LoopSlot>'
            .. '<ScrollerTimePreserver><LeftTime Value="0" /><RightTime Value="0" /></ScrollerTimePreserver></ClipEnvelope>',
            i - 1, CC_MARK:format(Als.controllerTarget(Cc)), table.concat(Ev))
    end
    return table.concat(Out)
end

-- points the clip envelope placeholders of a written track at its own MIDI controller targets; envelopes whose
-- target the track lacks are dropped
function Als.resolveControllers(Text)
    if not Text:find("@@CC_TARGET_", 1, true) then return Text end
    local Block = Text:match("<MidiControllers>.-</MidiControllers>") or ""
    local Ids = {}
    for N, Id in Block:gmatch('<ControllerTargets%.(%d+) Id="(%d+)"') do Ids[tonumber(N)] = Id end
    Text = Text:gsub('<ClipEnvelope Id="%d+"><EnvelopeTarget><PointeeId Value="@@CC_TARGET_(%d+)@@" />.-</ClipEnvelope>', function(N)
        local Id = Ids[tonumber(N)]
        if not Id then return "" end
        return nil
    end)
    return (Text:gsub("@@CC_TARGET_(%d+)@@", function(N) return Ids[tonumber(N)] end))
end

function Writer:slots(Clips, Color)
    local Parts = {}
    for i = 1, self.SceneCount do
        local Clip = Clips and Clips[i]
        if Clip then
            Parts[#Parts + 1] = self:fill("slot_clip", { SLOT_ID = i - 1, CLIP = self:clip(Clip, Color, true) })
        else
            Parts[#Parts + 1] = self:fill("slot_empty", { SLOT_ID = i - 1 })
        end
    end
    return table.concat(Parts)
end

-- Session audio clip of a rendered sound: Clip = { name, length (beats), sample = { rel, abs, frames, rate, size } }.
-- Warp markers come from the project tempo, so the render plays in time whatever Live's tempo.
function Writer:audioClip(Clip, Color)
    local S = Clip.sample
    local Seconds = S.frames / S.rate
    return self:fill("clip_audio", {
        CLIP_ID = 0, LENGTH = num(Clip.length or Seconds * self.Tempo / 60), NAME = Als.escape(Clip.name or ""),
        COLOR = Clip.color or Color, REL_PATH = Als.escape(S.rel), ABS_PATH = Als.escape(S.abs or S.rel),
        FILE_SIZE = S.size or 0, FRAMES = S.frames, SAMPLE_RATE = S.rate,
        WARP_SEC = num(Seconds), WARP_BEATS = num(Seconds * self.Tempo / 60),
    })
end

function Writer:audioSlots(Clips, Color)
    local Parts = {}
    for i = 1, self.SceneCount do
        local Clip = Clips and Clips[i]
        if Clip and Clip.sample then
            Parts[#Parts + 1] = self:fill("slot_audio_clip", { SLOT_ID = i - 1, CLIP = self:audioClip(Clip, Color) })
        else
            Parts[#Parts + 1] = self:fill("slot_audio_empty", { SLOT_ID = i - 1 })
        end
    end
    return table.concat(Parts)
end

function Writer:repeated(Name)
    local Parts = {}
    for i = 1, self.SceneCount do
        Parts[#Parts + 1] = self:fill(Name, { SLOT_ID = i - 1 })
    end
    return table.concat(Parts)
end

function Writer:part(Name, Sample, RootKey, Id, KeyMin, KeyMax)
    return self:fill("sample_part", {
        NAME = Als.escape(Name), ROOT_KEY = RootKey or 60, PART_ID = Id or 1,
        KEY_MIN = KeyMin or 0, KEY_MAX = KeyMax or 127,
        SAMPLE_END = math.max(0, Sample.frames - 1), FRAMES = Sample.frames, SAMPLE_RATE = Sample.rate,
        REL_PATH = Als.escape(Sample.rel), ABS_PATH = Als.escape(Sample.abs or Sample.rel), FILE_SIZE = Sample.size or 0,
    })
end

function Writer:simpler(Name, Sample, RootKey, Template)
    return self:fill(Template or "device_simpler", { SAMPLE_PART = self:part(Name, Sample, RootKey) })
end

-- multi-sample instrument: Live's Sampler with one part per zone { sample, root, low, high }
function Writer:sampler(Name, Zones)
    local Parts = {}
    for i, Z in ipairs(Zones) do
        local File = (Z.sample.rel or ""):match("([^/]+)%.[^.]+$") or Name
        Parts[#Parts + 1] = self:part(File, Z.sample, Z.root, i, Z.low, Z.high)
    end
    return self:fill("device_sampler_track", { SAMPLE_PART = table.concat(Parts) })
end

-- Sets one parameter inside a device's XML: Path names nested tags ("Bands.0/ParameterA/Freq"); the last one is
-- a Live parameter (<Tag><LomId .../><Manual Value="..." />). Unknown paths leave the text unchanged.
function Als.setParam(Text, Path, Value)
    local Pos = 1
    local Segs = {}
    for Seg in Path:gmatch("[^/]+") do Segs[#Segs + 1] = Seg end
    for i = 1, #Segs - 1 do
        local S = Text:find("<" .. Segs[i]:gsub("%p", "%%%0") .. "[ >]", Pos)
        if not S then return Text end
        Pos = S
    end
    local Tag = Segs[#Segs]
    local S, E = Text:find("<" .. Tag .. "><LomId Value=\"%d+\" /><Manual Value=\"", Pos)
    if not S then return Text end
    local Close = Text:find('"', E + 1, true)
    local V = type(Value) == "number" and num(Value) or tostring(Value)
    return Text:sub(1, E) .. V .. Text:sub(Close)
end

-- Applies a Maschine sampler envelope to a Live Sampler/Simpler: one-shot plays the whole sample (sustain at full
-- level, release as long as the longest sample); otherwise attack/decay/sustain/release (ms, sustain 0-1).
function Als.envelope(Text, Env, Seconds)
    if not Env then return Text end
    local P = "VolumeAndPan/Envelope/"
    local function clamp(X, Lo, Hi) return math.max(Lo, math.min(Hi, X)) end
    local F = Env.filter
    if F then
        local Q = "Filter/SimplerFilter/"
        Text = Als.setParam(Text, Q .. "Type", F.type)
        Text = Als.setParam(Text, Q .. "Slope", F.slope24 and "true" or "false")
        if F.freq then Text = Als.setParam(Text, Q .. "Freq", F.freq) end
        if F.res then Text = Als.setParam(Text, Q .. "Res", F.res) end
        if F.drive then Text = Als.setParam(Text, Q .. "Drive", F.drive) end
        local E = F.env
        if E then
            local R = Q .. "Envelope/"
            Text = Als.setParam(Text, R .. "Amount", E.amount)
            if E.attack then Text = Als.setParam(Text, R .. "AttackTime", clamp(E.attack, 0.1, 20000)) end
            if E.decay then Text = Als.setParam(Text, R .. "DecayTime", clamp(E.decay, 1, 60000)) end
            if E.sustain then Text = Als.setParam(Text, R .. "SustainLevel", clamp(E.sustain, 0, 1)) end
            if E.release then Text = Als.setParam(Text, R .. "ReleaseTime", clamp(E.release, 1, 60000)) end
        end
    end
    if Env.oneshot then
        Text = Als.setParam(Text, P .. "SustainLevel", 1)
        return Als.setParam(Text, P .. "ReleaseTime", clamp((Seconds or 10) * 1000 + 50, 1, 60000))
    end
    if Env.attack then Text = Als.setParam(Text, P .. "AttackTime", clamp(Env.attack, 0.1, 20000)) end
    if Env.decay then Text = Als.setParam(Text, P .. "DecayTime", clamp(Env.decay, 1, 60000)) end
    if Env.sustain then Text = Als.setParam(Text, P .. "SustainLevel", clamp(Env.sustain, 0.0003162277571, 1)) end
    if Env.release then Text = Als.setParam(Text, P .. "ReleaseTime", clamp(Env.release, 1, 60000)) end
    return Text
end

-- effect devices after an instrument (ids only need to be unique within the chain)
function Writer:fx(List)
    local Out = {}
    for i, F in ipairs(List or {}) do
        local Vars = { DEVICE_ID = 9 + i, ON = F.on == false and "false" or "true" }
        if F.plugin then
            Vars.BUFFER = F.state and Als.hex(F.state) or template("buffer_fx_" .. F.plugin, ".hex")
            Out[#Out + 1] = self:fill("device_fx_" .. F.plugin, Vars)
        elseif F.live then
            local Text = self:fill("device_live_" .. F.live, Vars)
            for Path, Value in pairs(F.set or {}) do Text = Als.setParam(Text, Path, Value) end
            Out[#Out + 1] = Text
        end
    end
    return table.concat(Out)
end

local TRACK_TEMPLATES = {
    massive = "track_massive_au", massive_vst = "track_massive_vst", monark = "track_monark",
    drums = "track_drums", simpler = "track_midi", sampler = "track_midi", midi = "track_midi", audio = "track_audio",
}

function Writer:track(T, GroupId)
    self.TrackId = self.TrackId + 1
    local Vars = {
        TRACK_ID = self.TrackId, NAME = Als.escape(T.name), COLOR = T.color or -1,
        GROUP_ID = GroupId or -1,
        OUT_TARGET = GroupId and "AudioOut/GroupTrack" or "AudioOut/Main",
        OUT_UPPER = GroupId and "Group" or "Master",
        SLOTS = T.kind ~= "audio" and self:slots(T.clips, T.color) or "", ARR_CLIPS = "", FREEZE_SLOTS = self:repeated("slot_freeze"),
        DEVICES = "", FX = self:fx(T.fx),
    }
    if T.kind == "audio" then
        Vars.SLOTS = self:audioSlots(T.clips, T.color)
        Vars.FREEZE_SLOTS = self:repeated("slot_audio_freeze")
        Vars.ACTIVE = T.active == false and "false" or "true"
    elseif T.kind == "drums" then
        local Branches = {}
        for i, Pad in ipairs(T.pads or {}) do
            Branches[#Branches + 1] = self:fill("drum_branch", {
                TRACK_ID = self.TrackId, BRANCH_ID = i - 1, NAME = Als.escape(Pad.name), RECEIVING_NOTE = 128 - Pad.note,
                COLOR = Pad.color or T.color or -1,
                DEVICES = (Pad.sample and self:simpler(Pad.name, Pad.sample, Pad.root_key) or "") .. self:fx(Pad.fx),
            })
        end
        Vars.BRANCHES = table.concat(Branches)
    elseif T.kind == "sampler" and T.zones and #T.zones > 0 then
        local Longest = 0
        for _, Z in ipairs(T.zones) do Longest = math.max(Longest, Z.sample.frames / Z.sample.rate) end
        Vars.DEVICES = Als.envelope(self:sampler(T.name, T.zones), T.envelope, Longest)
    elseif T.kind == "simpler" and T.sample then
        Vars.DEVICES = Als.envelope(self:simpler(T.name, T.sample, T.root_key, "device_simpler_track"), T.envelope,
                                    T.sample.frames / T.sample.rate)
    elseif T.kind == "midi" and not T.empty then  -- plugin Ableton lacks: playable stand-in synth
        Vars.DEVICES = self:fill("device_standin", {})
    elseif T.kind == "plugin" then
        Vars.BUFFER = T.state and Als.hex(T.state) or template("buffer_" .. T.plugin, ".hex")
    elseif T.devices_xml then  -- raw device XML (tests)
        Vars.DEVICES = self:renumber(T.devices_xml)
    end
    local Name = T.kind == "plugin" and ("track_plugin_" .. T.plugin) or TRACK_TEMPLATES[T.kind] or "track_midi"
    return Als.deactivate(Als.resolveControllers(self:fill(Name, Vars)), T.muted)
end

-- switches a track off (its activator, the first <Speaker> in the track) when Muted
function Als.deactivate(Text, Muted)
    if not Muted then return Text end
    return (Text:gsub('(<Speaker><LomId Value="%d+" /><Manual Value=")true(")', "%1false%2", 1))
end

function Als.build(Model)
    local W = setmetatable({ NextId = 100, TrackId = 10, Tempo = Model.tempo or 120 }, Writer)
    local Scenes = Model.scenes or {}
    if #Scenes == 0 then Scenes = { { name = "" } } end
    W.SceneCount = math.max(#Scenes, 8)

    local Tracks = {}
    for _, G in ipairs(Model.groups or {}) do
        local GroupId = nil
        if not G.ungrouped then
            W.TrackId = W.TrackId + 1
            GroupId = W.TrackId
            Tracks[#Tracks + 1] = Als.deactivate(W:fill("track_group", {
                TRACK_ID = GroupId, NAME = Als.escape(G.name), COLOR = G.color or -1,
                GROUP_SLOTS = W:repeated("slot_group"), FX = W:fx(G.fx),
            }), G.muted)
        end
        for _, T in ipairs(G.tracks or {}) do
            Tracks[#Tracks + 1] = W:track(T, GroupId)
        end
    end

    local SceneXml = {}
    for i = 1, W.SceneCount do
        local S = Scenes[i] or { name = "" }
        SceneXml[#SceneXml + 1] = W:fill("scene", {
            SCENE_ID = i - 1, NAME = Als.escape(S.name or ""), COLOR = S.color or -1, TEMPO = num(Model.tempo or 120),
        })
    end

    local Returns = W:fill("track_returns", {
        RETURN_ID_0 = W.TrackId + 1, RETURN_ID_1 = W.TrackId + 2,
    })

    local Text = W:fill("liveset", {
        TRACKS = table.concat(Tracks) .. Returns, SCENES = table.concat(SceneXml),
        TEMPO = num(Model.tempo or 120), NEXT_POINTEE_ID = 0,
    })
    -- the set's own ids were renumbered last, so the counter now holds the highest id
    return (Text:gsub('<NextPointeeId Value="0"', '<NextPointeeId Value="' .. (W.NextId + 1) .. '"', 1))
end

function Als.write(Model, Path)
    local Xml = Als.build(Model)
    local F, Err = io.open(Path, "wb")
    if not F then return nil, Err end
    Gzip.write(F, Xml)
    F:close()
    return #Xml
end

return Als
