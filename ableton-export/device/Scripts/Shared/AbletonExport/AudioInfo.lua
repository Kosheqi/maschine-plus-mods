------------------------------------------------------------------------------------------------------------------------
-- Reads frame count and sample rate from WAV and AIFF headers.
------------------------------------------------------------------------------------------------------------------------

local AudioInfo = {}

-- 80-bit IEEE extended (AIFF sample rate) to number
local function extended(Bytes)
    local Exp = ((Bytes:byte(1) & 0x7F) << 8) | Bytes:byte(2)
    local Mant = 0.0  -- float: 64 mantissa bits overflow Lua integers
    for i = 3, 10 do Mant = Mant * 256.0 + Bytes:byte(i) end
    if Exp == 0 and Mant == 0 then return 0 end
    return Mant * 2.0 ^ (Exp - 16383 - 63)
end

local function wav(F, Size)
    local Rate, Channels, Bits, DataSize
    F:seek("set", 12)
    while true do
        local Header = F:read(8)
        if not Header or #Header < 8 then break end
        local Id, Len = string.unpack("<c4I4", Header)
        if Id == "fmt " then
            local Fmt = F:read(Len)
            local _, Ch, SR, _, _, BPS = string.unpack("<I2I2I4I4I2I2", Fmt)
            Channels, Rate, Bits = Ch, SR, BPS
        elseif Id == "data" then
            DataSize = math.min(Len, Size - F:seek())
            break
        else
            F:seek("cur", Len + (Len % 2))
        end
    end
    if Rate and DataSize and Channels and Bits and Channels > 0 and Bits > 0 then
        return math.floor(DataSize / (Channels * Bits / 8)), Rate
    end
end

local function aiff(F)
    F:seek("set", 12)
    while true do
        local Header = F:read(8)
        if not Header or #Header < 8 then break end
        local Id, Len = string.unpack(">c4I4", Header)
        if Id == "COMM" then
            local Comm = F:read(Len)
            local _, Frames = string.unpack(">I2I4", Comm)
            return Frames, math.floor(extended(Comm:sub(9, 18)) + 0.5)
        end
        F:seek("cur", Len + (Len % 2))
    end
end

-- Returns {frames, rate, size} or nil plus an error
function AudioInfo.read(Path)
    local F, Err = io.open(Path, "rb")
    if not F then return nil, Err end
    local Size = F:seek("end")
    F:seek("set", 0)
    local Magic = F:read(12) or ""
    local Ok, Frames, Rate = pcall(function()
        if Magic:sub(1, 4) == "RIFF" and Magic:sub(9, 12) == "WAVE" then return wav(F, Size) end
        if Magic:sub(1, 4) == "FORM" and (Magic:sub(9, 12) == "AIFF" or Magic:sub(9, 12) == "AIFC") then return aiff(F) end
    end)
    F:close()
    if not Ok then return nil, Frames end
    if not Frames then return nil, "unknown audio format: " .. Path end
    return { frames = Frames, rate = Rate, size = Size }
end

return AudioInfo
