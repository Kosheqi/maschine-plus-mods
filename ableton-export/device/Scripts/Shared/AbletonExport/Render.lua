------------------------------------------------------------------------------------------------------------------------
-- Renders every sound of every scene in one go with Maschine's own audio export (Source = Sound).
--
-- What Maschine does (seen on the device, 3.7.3): NI.GUI.DialogAccess.openAudioExport only returns when the export
-- dialog is closed and the render is finished; Maschine shows its own "Exporting Audio" progress meanwhile. With
-- Source = Sound it writes one file per sound and scene:
--     Native Instruments/Maschine 3/Exports/<Project>/<NNN> <Scene> - <Group> - <Sound>.wav
-- The dialog is confirmed by a separate timer (the File page's own timer call is blocked inside openAudioExport);
-- if Maschine doesn't run timers while the dialog is open, the user presses EXPORT on it.
------------------------------------------------------------------------------------------------------------------------

local Render = {}

Render.SOURCE_SOUND = 2   -- getOutputSourceParameter: 0 = Master, 1 = Group, 2 = Sound
Render.SCENES_ALL = 0     -- getSceneScopeParameter: 0 = All, 1 = Selected
Render.EXPORTS = "/Native Instruments/Maschine 3/Exports"

local function setEnum(P, V)
    if P and P:getValue() ~= V then NI.DATA.ParameterAccess.setEnumParameterNoUndo(App, P, V) end
end

local function setBool(P, V)
    if P and P:getValue() ~= V then NI.DATA.ParameterAccess.setBoolParameterNoUndo(App, P, V) end
end

function Render.topPage()
    local Ok, Top = pcall(function() return NHLController:getPageStack():getTopPage() end)
    return Ok and Top or nil
end

function Render.dialogUp()
    return Render.topPage() == NI.HW.PAGE_AUDIO_EXPORT
end

-- presses EXPORT on the audio export dialog once it is on top (runs from the controller timer)
local Confirmer = { tries = 0 }

function Confirmer:onTimer()
    self.tries = self.tries + 1
    if Render.dialogUp() then
        if self.Log then self.Log("    pressing EXPORT on the dialog (timer call " .. self.tries .. ")") end
        self.pressed = true
        App:getHardwareInputManager():onButton(NI.HW.HWDIALOG_RESULT_OK)
    elseif self.tries < 40 and self.Controller then
        self.Controller:setTimer(self, 5)
    end
end

-- Switches to the Idea Space if the Timeline is showing; true if it did (so showTimeline can switch back)
function Render.showIdeas(Log)
    local Switched = false
    pcall(function()
        local Song = NI.DATA.StateHelper.getFocusSong(App)
        if Song and not Song:getArrangerState():isViewInIdeaSpace() then
            NI.DATA.SongAccess.focusIdeas(App, Song)
            Switched = true
            Log("  Timeline was showing: Idea Space for the render (the Timeline would render its loop, not the scenes)")
        end
    end)
    return Switched
end

function Render.showTimeline(Log)
    pcall(function()
        NI.DATA.SongAccess.focusSongTimeline(App, NI.DATA.StateHelper.getFocusSong(App))
        Log("  back to the Timeline")
    end)
end

-- Renders; returns the folder with the files (or nil, reason). Blocks until Maschine is done.
function Render.renderAll(ProjectName, SdRoot, Controller, Log, Muted)
    if Render.dialogUp() then return nil, "the audio export dialog is already open" end
    local Dir = SdRoot .. Render.EXPORTS .. "/" .. ProjectName

    -- an earlier export of this project would mix in old files: move its folder aside (kept, not deleted)
    local Aside = Dir .. " (before Ableton export " .. os.date("%Y-%m-%d %H%M%S") .. ")"
    if os.rename(Dir, Aside) then Log("  earlier audio export moved to " .. Aside) end

    local O = App:getAudioExportOptions()
    local Saved = {
        source = O:getOutputSourceParameter():getValue(),
        scenes = O:getSceneScopeParameter():getValue(),
        split = O:getSplitBySectionParameter():getValue(),
    }
    setEnum(O:getOutputSourceParameter(), Render.SOURCE_SOUND)
    setEnum(O:getSceneScopeParameter(), Render.SCENES_ALL)
    setBool(O:getSplitBySectionParameter(), false)

    -- muted groups/sounds render as silence: unmute them for the render only
    local Unmuted = {}
    for _, M in ipairs(Muted or {}) do
        local P = M.object and M.object:getMuteParameter()
        if P and P:getValue() then
            setBool(P, false)
            Unmuted[#Unmuted + 1] = P
            Log("  unmuted for the render: " .. M.name)
        end
    end

    Confirmer.tries, Confirmer.pressed, Confirmer.Log, Confirmer.Controller = 0, false, Log, Controller
    if Controller then Controller:setTimer(Confirmer, 10) end
    local T0 = os.time()
    Log("  opening Maschine's audio export (Source = Sound, all scenes)")
    NI.GUI.DialogAccess.openAudioExport(App)
    Log(string.format("  audio export finished after %d s (%s)", os.time() - T0,
        Confirmer.pressed and "confirmed automatically" or "confirmed on the Maschine"))
    if Controller then Controller:setTimer(Confirmer, 0) end

    for _, P in ipairs(Unmuted) do setBool(P, true) end  -- muted again
    setEnum(O:getOutputSourceParameter(), Saved.source)
    setEnum(O:getSceneScopeParameter(), Saved.scenes)
    setBool(O:getSplitBySectionParameter(), Saved.split)
    return Dir
end

return Render
