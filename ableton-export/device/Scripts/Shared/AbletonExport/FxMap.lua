------------------------------------------------------------------------------------------------------------------------
-- Converts the settings of Maschine's internal effects into parameter values of the Live device that stands in.
--
-- Input: the effect's parameters as Maschine shows them, by name and by position ("p<page>/<index>"), each
-- { text = "-11.6 dB", norm = 0.193 }. Output: { ["<path in the Live device>"] = value }, where the path names
-- nested tags ("Bands.0/ParameterA/Freq") and the value goes into that parameter's <Manual Value>.
-- The two effects work differently, so these are approximations: the main settings, not an exact copy.
------------------------------------------------------------------------------------------------------------------------

local FxMap = {}

local function num(P, Default)
    if not P or not P.text then return Default end
    local N = tonumber((P.text:match("[-+]?%d+%.?%d*")))
    if not N then return Default end
    if P.text:find("kHz") then N = N * 1000 end
    if P.text:find(" s$") then N = N * 1000 end  -- seconds -> ms
    return N
end

local function pct(P, Default)
    local N = num(P, nil)
    if N == nil then return Default end
    return N / 100
end

local function clamp(X, Lo, Hi) return math.max(Lo, math.min(Hi, X)) end

local function dbToGain(Db) return 10 ^ (Db / 20) end

-- Live's Auto Filter cutoff is on a note scale (69 = 440 Hz)
local function hzToNote(Hz) return 69 + 12 * math.log(math.max(Hz, 10) / 440, 2) end

FxMap.convert = {}

FxMap.convert["Compressor"] = function(P)
    local Amount = pct(P["Amount"], 0.5)
    return {
        Threshold = dbToGain(clamp(num(P["Threshold"], 0), -60, 0)),
        Ratio = clamp(1 + 9 * Amount * Amount, 1, 20),  -- "Amount" has no unit; approximate ratio
        Attack = clamp(num(P["Attack"], 1), 0.01, 1000),
        Release = clamp(num(P["Release"], 50), 1, 3000),
        Gain = clamp(num(P["p0/6"] or P["Gain"], 0), -36, 36),
    }
end

FxMap.convert["Limiter"] = function(P)
    return {
        Gain = clamp(-num(P["Threshold"], 0), 0, 24),  -- Live limits at the ceiling: drive by the threshold
        Ceiling = clamp(num(P["Ceiling"], -0.3), -24, 0),
        Release = clamp(num(P["Release"], 100), 1, 3000),
    }
end
FxMap.convert["Maximizer"] = FxMap.convert["Limiter"]

FxMap.convert["EQ"] = function(P)
    local Out = {}
    for Band = 0, 3 do
        local F, G = P["p0/" .. (Band * 2)], P["p0/" .. (Band * 2 + 1)]
        if F and F.text:find("Hz") then Out["Bands." .. Band .. "/ParameterA/Freq"] = clamp(num(F, 1000), 10, 22000) end
        if G and G.text:find("dB") then Out["Bands." .. Band .. "/ParameterA/Gain"] = clamp(num(G, 0), -15, 15) end
    end
    return Out
end

FxMap.convert["Filter"] = function(P)
    local Mode = (P["Mode"] and P["Mode"].text or ""):upper()
    local Type = ({ LP = 0, HP = 1, BP = 2, NOTCH = 3, BR = 3 })[Mode] or 0
    return {
        FilterType = Type,
        Cutoff = clamp(hzToNote(num(P["Cutoff"], 20000)), 20, 135),
        Resonance = clamp(pct(P["Resonance"], 0.1), 0, 1.25),
    }
end

FxMap.convert["Reverb"] = function(P)
    return {
        DecayTime = clamp(num(P["Reverb Time"], 1200), 200, 60000),
        PreDelay = clamp(num(P["Pre Delay"], 2.5), 0.5, 250),
        MixDirect = clamp(pct(P["Mix"], 0.3), 0, 1),  -- Live Reverb's Dry/Wet
    }
end
FxMap.convert["Reverb (Legacy)"] = FxMap.convert["Reverb"]

-- Live's synced delay steps, in sixteenths
local SIXTEENTHS = { [1] = 0, [2] = 1, [3] = 2, [4] = 3, [5] = 4, [6] = 5, [8] = 6, [16] = 7 }

FxMap.convert["Beat Delay"] = function(P)
    local Out = { Feedback = clamp(pct(P["Feedback"], 0.5), 0, 0.95), DryWet = clamp(pct(P["Mix"], 0.5), 0, 1) }
    local A, B = (P["Time"] and P["Time"].text or ""):match("(%d+)/(%d+)")
    if A then
        local Sixteenths = tonumber(A) * 16 / tonumber(B)
        local Best, Diff = 2, math.huge
        for S, Index in pairs(SIXTEENTHS) do
            if math.abs(S - Sixteenths) < Diff then Best, Diff = Index, math.abs(S - Sixteenths) end
        end
        Out.DelayLine_SyncL, Out.DelayLine_SyncR = "true", "true"
        Out.DelayLine_SyncedSixteenthL, Out.DelayLine_SyncedSixteenthR = Best, Best
    end
    return Out
end

FxMap.convert["Chorus"] = function(P)
    return { Amount = clamp(pct(P["Amount"], 0.5), 0, 1), DryWet = clamp(pct(P["Mix"], 0.5), 0, 1) }
end

FxMap.convert["Saturator"] = function(P)
    return { PreDrive = clamp(num(P["Input"], 0) + num(P["Drive"], 0), -36, 36) }
end

FxMap.convert["Grain Delay"] = function(P)
    return { Pitch = clamp(num(P["Pitch"], 0), -36, 12), NewDryWet = clamp(pct(P["Mix"], 1), 0, 1) }
end

FxMap.convert["Transient Master"] = function(P)
    return {
        TransientShaping = clamp((num(P["Attack"], 0) - num(P["Sustain"], 0)) / 200, -1, 1),
        DriveAmount = 0,  -- Drum Buss would add drive that Transient Master doesn't have
    }
end

-- The amp envelope of Maschine's Sampler, from its parameters: { oneshot = true } or { attack, decay, sustain,
-- release } (ms, sustain 0-1); nil when nothing recognisable was found.
function FxMap.envelope(P)
    if not P then return nil end
    for _, V in pairs(P) do
        if type(V) == "table" and V.text and V.text:lower():gsub("[%s%-_]", ""):find("oneshot") then
            return { oneshot = true }
        end
    end
    local Ahd = false
    for _, V in pairs(P) do
        if type(V) == "table" and V.text and V.text:upper():find("^%s*AHD%s*$") then Ahd = true end
    end
    local Env = {}
    local function ms(Name)
        local V = P[Name]
        if V and V.text and (V.text:find("ms") or V.text:find(" s$")) then return num(V, nil) end
    end
    Env.attack, Env.decay, Env.release = ms("Attack"), ms("Decay"), ms("Release")
    local S = P["Sustain"]
    if S and S.text then
        if S.text:find("dB") then Env.sustain = 10 ^ (num(S, 0) / 20)
        elseif S.text:find("%%") then Env.sustain = num(S, 100) / 100
        else Env.sustain = num(S, nil) end  -- shown as 0.00-1.00
    end
    if Ahd then
        -- AHD ignores the note length: hold + decay, then silence; the release must not cut it short
        local Fall = (ms("Hold") or 0) + (Env.decay or 0)
        if Fall > 0 then Env.decay, Env.release = Fall, Fall end
        Env.sustain = 0
    end
    if next(Env) == nil then return nil end
    return Env
end

-- The Sampler's filter (page 2) and its modulation envelope (page 3) as Live Sampler/Simpler filter settings:
-- { type, slope24, freq, res, drive, env = { attack, decay, sustain, release, amount } }; nil when the filter is off.
local FILTER_TYPES = { LP = 0, HP = 1, BP = 2, NOTCH = 3, BR = 3 }

function FxMap.samplerFilter(P)
    if not P then return nil end
    local Kind = P["p2/4"] and P["p2/4"].text or ""
    local Letters, Poles = Kind:upper():match("^%s*(%a+)(%d?)")
    local Type = Letters and FILTER_TYPES[Letters]
    if not Type then return nil end
    local F = {
        type = Type,
        slope24 = Poles ~= "2",  -- LP2 = 12 dB/oct, LP4 = 24
        freq = P["p2/5"] and P["p2/5"].text:find("Hz") and clamp(num(P["p2/5"], 22000), 30, 22000) or nil,
        res = P["p2/6"] and clamp(pct(P["p2/6"], 0) * 1.25, 0, 1.25) or nil,
        drive = P["p2/1"] and clamp(pct(P["p2/1"], 0) * 24, 0, 24) or nil,
    }
    -- modulation envelope: ADSR (p3/0-3) or AHD (Attack, Hold, Decay); its cutoff amount on p3/5
    local function ms(V) if V and V.text and (V.text:find("ms") or V.text:find(" s$")) then return num(V, nil) end end
    local Amount = P["p3/5"] and pct(P["p3/5"], 0) or 0
    if Amount ~= 0 then
        local E = { amount = clamp(Amount * 120, -72, 72), attack = ms(P["p3/0"]) }  -- full range ~10 octaves
        local Second = P["p3/1"]
        if Second and P["p3/2"] and P["p3/2"].text and not P["p3/2"].text:find("ms") and not P["p3/2"].text:find(" s$") then
            E.decay, E.sustain, E.release = ms(Second), num(P["p3/2"], 0), ms(P["p3/3"])  -- ADSR
        else
            local Fall = (ms(Second) or 0) + (ms(P["p3/2"]) or 0)  -- AHD
            E.decay, E.sustain, E.release = Fall, 0, Fall
        end
        F.env = E
    end
    return F
end

-- { path = value } for an effect, or {} when there is no conversion (the Live device keeps its defaults)
function FxMap.settings(MaschineName, Params)
    local F = FxMap.convert[MaschineName]
    if not F or not Params then return {} end
    local Ok, Out = pcall(F, Params)
    return Ok and Out or {}
end

return FxMap
