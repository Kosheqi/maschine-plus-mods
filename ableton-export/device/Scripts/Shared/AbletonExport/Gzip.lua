------------------------------------------------------------------------------------------------------------------------
-- Minimal gzip writer (Lua 5.3+): deflate "stored" blocks, no compression.
-- Ableton reads any valid gzip stream, so this is enough for .als files.
------------------------------------------------------------------------------------------------------------------------

local Gzip = {}

local CRC_TABLE = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if c & 1 == 1 then
            c = 0xEDB88320 ~ (c >> 1)
        else
            c = c >> 1
        end
    end
    CRC_TABLE[i] = c
end

function Gzip.crc32(Data, Crc)
    Crc = (Crc or 0) ~ 0xFFFFFFFF
    local byte = string.byte
    local Len = #Data
    local Chunk = 4096
    for Start = 1, Len, Chunk do
        local Bytes = { byte(Data, Start, math.min(Start + Chunk - 1, Len)) }
        for i = 1, #Bytes do
            Crc = CRC_TABLE[(Crc ~ Bytes[i]) & 0xFF] ~ (Crc >> 8)
        end
    end
    return Crc ~ 0xFFFFFFFF
end

-- Writes Data gzipped to an open binary file handle.
function Gzip.write(File, Data)
    File:write("\31\139\8\0\0\0\0\0\0\255")  -- magic, deflate, no flags, mtime 0, xfl 0, OS unknown
    local Len = #Data
    local Pos = 1
    repeat
        local N = math.min(65535, Len - Pos + 1)
        local Final = (Pos + N > Len) and 1 or 0
        File:write(string.pack("<BI2I2", Final, N, (~N) & 0xFFFF))
        File:write(Data:sub(Pos, Pos + N - 1))
        Pos = Pos + N
    until Pos > Len
    File:write(string.pack("<I4I4", Gzip.crc32(Data), Len & 0xFFFFFFFF))
end

return Gzip
