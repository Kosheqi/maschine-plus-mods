------------------------------------------------------------------------------------------------------------------------
-- Reads plugin states out of a saved Maschine project (.mxprj).
--
-- Every plugin slot in the file holds its id ("Native Instruments:VST3:INSTR:<class id>"), a length-prefixed display
-- name, and then a standard VST3 preset: "VST3", version (u32), class id (32 chars), offset of the chunk list (u64),
-- the chunks, and "List" (u32 count, then id / u64 offset / u64 size per chunk; offsets count from "VST3").
-- The "Comp" chunk is the plugin's own state: for NI plugins the same bytes Live keeps in a VST2 device's <Buffer>.
------------------------------------------------------------------------------------------------------------------------

local PluginState = {}

local function u32(S, i)
    local a, b, c, d = S:byte(i, i + 3)
    if not d then return nil end
    return a | (b << 8) | (c << 16) | (d << 24)
end

local function u64(S, i)
    local Lo, Hi = u32(S, i), u32(S, i + 4)
    if not Lo or not Hi then return nil end
    return Lo + Hi * 4294967296
end

-- the chunk named Id of the VST3 preset starting at Base (position of "VST3"), or nil
local function chunk(Data, Base, Id)
    local ListOffset = u64(Data, Base + 40)
    if not ListOffset then return nil end
    local L = Base + ListOffset
    if Data:sub(L, L + 3) ~= "List" then return nil end
    local Count = u32(Data, L + 4) or 0
    for k = 0, math.min(Count, 16) - 1 do
        local E = L + 8 + k * 20
        if Data:sub(E, E + 3) == Id then
            local Off, Size = u64(Data, E + 4), u64(Data, E + 12)
            if Off and Size and Base + Off + Size - 1 <= #Data then
                return Data:sub(Base + Off, Base + Off + Size - 1)
            end
        end
    end
    return nil
end

-- All plugin entries in file order: { id = "...", name = "FM8", state = <Comp chunk or nil> }
function PluginState.parse(Data)
    local Entries = {}
    local Pos = 1
    while true do
        local S, E, Id = Data:find("(%u[%w%._%- ]*:VST3?:%u+:%x+)", Pos)
        if not S then break end
        Pos = E + 1
        -- the display name: [01][len][name] right after the id
        local Name
        local Len = Data:byte(E + 2)
        if Data:byte(E + 1) == 1 and Len and Len > 0 and Len < 128 then Name = Data:sub(E + 3, E + 2 + Len) end
        -- the VST3 preset follows within a few bytes
        local Base = Data:find("VST3", E + 1, true)
        local State
        if Base and Base - E < 64 + (Len or 0) then
            State = chunk(Data, Base, "Comp")
            if State then Pos = Base + 48 + #State end
        end
        Entries[#Entries + 1] = { id = Id, name = Name, state = State }
    end
    return Entries
end

function PluginState.read(Path)
    local F, Err = io.open(Path, "rb")
    if not F then return nil, Err end
    local Data = F:read("a")
    F:close()
    return PluginState.parse(Data), Data
end

-- Hands out the entries in file order: next(Name) returns the first unused entry with that name after the last one taken.
function PluginState.cursor(Entries)
    local K = 1
    return function(Name)
        for i = K, #Entries do
            if Entries[i].name == Name then
                K = i + 1
                return Entries[i]
            end
        end
        return nil
    end
end

return PluginState
