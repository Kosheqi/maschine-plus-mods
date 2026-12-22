------------------------------------------------------------------------------------------------------------------------
-- Reads recorded MIDI controller events (mod wheel and other CCs) out of a saved Maschine project (.mxprj).
--
-- Maschine's scripts can only see a pattern's notes, so the controller events come from the project file. There every
-- number is a token: a length byte (0-8) and that many bytes, little-endian. Events are objects of the classes
-- NI::MASCHINE::DATA::NoteEvent and ::MidiEvent; a class gets a one-byte id on its first use in the file, written
-- right before its name: 01 <class id> 01 <name length> <name> (the first object also carries a short class header).
--
--   every event:  <object id> <position in ticks> 01 <class id> ...
--   NoteEvent:    ... <id> <id> <id> 00 <length in ticks> <probability byte> <pitch> <velocity>
--   MidiEvent:    ... <id> <id> 00 <kind> <number> <value>        kind 4 = control change (number = CC number)
--
-- The events of one sound in one pattern sit together in the file, but nothing there names the sound or the
-- pattern. So the file's event runs are matched to the notes the exporter read through the API: a pattern's notes
-- for a sound find the run holding exactly those notes, and that run's CCs belong to the same clip.
-- Checked against Maschine's own MIDI export of the same pattern (a test project: all 10,209 CC 118 events, same ticks
-- and values). Other MidiEvent kinds (pitch bend, aftertouch) were in none of the user's 30 projects: skipped.
------------------------------------------------------------------------------------------------------------------------

local MidiEvents = {}

MidiEvents.KIND_CC = 4
MidiEvents.MAX_GAP = 64   -- bytes between two events of the same run

-- the class id written before the class name, or nil
local function classId(Data, Name)
    local S = Data:find("NI::MASCHINE::DATA::" .. Name, 1, true)
    if not S or S < 5 then return nil end
    if Data:byte(S - 1) ~= #("NI::MASCHINE::DATA::" .. Name) or Data:byte(S - 2) ~= 1 or Data:byte(S - 4) ~= 1 then
        return nil
    end
    return Data:byte(S - 3), S
end

-- token at I: value, position after it (nil if I doesn't start a token)
local function token(Data, I)
    local N = Data:byte(I)
    if not N or N > 8 then return nil end
    local V = 0
    for k = N, 1, -1 do
        local B = Data:byte(I + k)
        if not B then return nil end
        V = V * 256 + B
    end
    return V, I + 1 + N
end

-- an object id token (2 or 3 bytes) ends right before E
local function idEndsAt(Data, E)
    return (E - 3 >= 1 and Data:byte(E - 3) == 2) or (E - 4 >= 1 and Data:byte(E - 4) == 3)
end

-- the position token right before the class marker at K, read backwards: the one reading preceded by an object id
local function positionBefore(Data, K)
    for L = 4, 0, -1 do
        local S = K - L - 1
        if S >= 1 and Data:byte(S) == L and idEndsAt(Data, S) then
            local V = 0
            for k = L, 1, -1 do V = V * 256 + Data:byte(S + k) end
            return V
        end
    end
    return nil
end

-- the fields of the event whose class marker is at K: after the marker, and after the class header if K is the
-- class's first object (marker followed by the class name)
local function fieldsStart(Data, K, NameAt, Name)
    if NameAt and K == NameAt - 4 then  -- 01 <id> 01 <length> <name>
        return NameAt + #("NI::MASCHINE::DATA::" .. Name), true
    end
    return K + 2, false
end

-- id tokens from I, then a zero byte; returns the position after the zero, or nil
local function skipIds(Data, I, Count)
    for _ = 1, Count do
        local L = Data:byte(I)
        if L ~= 2 and L ~= 3 then return nil end
        I = I + 1 + L
    end
    if Data:byte(I) ~= 0 then return nil end
    return I + 1
end

local function parseNote(Data, K, NameAt)
    local I, Header = fieldsStart(Data, K, NameAt, "NoteEvent")
    local J
    if Header then  -- skip the class header's tokens up to the first id
        for _ = 1, 6 do
            J = skipIds(Data, I, 3)
            if J then break end
            local _, Next = token(Data, I)
            if not Next then return nil end
            I = Next
        end
    else
        J = skipIds(Data, I, 3)
    end
    if not J then return nil end
    local _, A = token(Data, J)          -- length
    if not A then return nil end
    local Pitch = token(Data, A + 1)     -- after the raw probability byte
    if not Pitch or Pitch > 127 then return nil end
    return Pitch
end

local function parseMidi(Data, K, NameAt)
    local I, Header = fieldsStart(Data, K, NameAt, "MidiEvent")
    local J
    if Header then
        for _ = 1, 6 do
            J = skipIds(Data, I, 2)
            if J then break end
            local _, Next = token(Data, I)
            if not Next then return nil end
            I = Next
        end
    else
        J = skipIds(Data, I, 2)
    end
    if not J then return nil end
    local Kind, A = token(Data, J)
    if not Kind then return nil end
    local Number, B = token(Data, A)
    if not Number then return nil end
    local Value = token(Data, B)
    if not Value then return nil end
    return Kind, Number, Value
end

-- All event runs of the file, in file order: { notes = { ["tick:pitch"] = count }, note_count, ccs = { {tick, cc, value} },
-- skipped = number of other MidiEvent kinds }
function MidiEvents.runs(Data)
    local NoteId, NoteName = classId(Data, "NoteEvent")
    local MidiId, MidiName = classId(Data, "MidiEvent")
    if not MidiId then return {} end   -- no MIDI events in this project
    local Events = {}
    local function scan(Id, Kind)
        if not Id then return end
        local Marker = string.char(1, Id)
        local K = 1
        while true do
            K = Data:find(Marker, K, true)
            if not K then break end
            local Tick = positionBefore(Data, K)
            if Tick then
                if Kind == "note" then
                    local Pitch = parseNote(Data, K, NoteName)
                    if Pitch then Events[#Events + 1] = { at = K, tick = Tick, pitch = Pitch } end
                else
                    local MKind, Number, Value = parseMidi(Data, K, MidiName)
                    if MKind then Events[#Events + 1] = { at = K, tick = Tick, kind = MKind, number = Number, value = Value } end
                end
            end
            K = K + 1
        end
    end
    scan(NoteId, "note")
    scan(MidiId, "midi")
    table.sort(Events, function(A, B) return A.at < B.at end)

    local Runs, Run, Last = {}, nil, -math.huge
    for _, E in ipairs(Events) do
        if not Run or E.at - Last > MidiEvents.MAX_GAP then
            Run = { notes = {}, note_count = 0, ccs = {}, skipped = 0 }
            Runs[#Runs + 1] = Run
        end
        Last = E.at
        if E.pitch then
            local Key = E.tick .. ":" .. E.pitch
            Run.notes[Key] = (Run.notes[Key] or 0) + 1
            Run.note_count = Run.note_count + 1
        elseif E.kind == MidiEvents.KIND_CC and E.number <= 127 and E.value <= 127 then
            Run.ccs[#Run.ccs + 1] = { E.tick, E.number, E.value }
        else
            Run.skipped = Run.skipped + 1
        end
    end
    local Out = {}
    for _, R in ipairs(Runs) do
        if #R.ccs > 0 or R.skipped > 0 then
            table.sort(R.ccs, function(A, B) return A[1] < B[1] end)
            Out[#Out + 1] = R
        end
    end
    return Out
end

-- Takes the run (unused so far) holding exactly Notes ({ {tick, pitch} }); returns its CCs and skipped count, or nil.
-- Runs: MidiEvents.runs(Data); Used: a table the caller keeps for the whole export.
function MidiEvents.take(Runs, Used, Notes)
    if #Notes == 0 then return nil end
    local Want = {}
    for _, N in ipairs(Notes) do
        local Key = N[1] .. ":" .. N[2]
        Want[Key] = (Want[Key] or 0) + 1
    end
    for i, R in ipairs(Runs) do
        if not Used[i] and R.note_count == #Notes then
            local Same = true
            for Key, C in pairs(Want) do
                if R.notes[Key] ~= C then Same = false break end
            end
            if Same then
                Used[i] = true
                return R.ccs, R.skipped
            end
        end
    end
    return nil
end

return MidiEvents
