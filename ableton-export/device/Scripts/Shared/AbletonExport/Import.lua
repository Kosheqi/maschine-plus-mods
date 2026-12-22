------------------------------------------------------------------------------------------------------------------------
-- Loads a sibling module both on the Maschine+ (require "Scripts/Shared/AbletonExport/X") and on the Mac in tests
-- (require "AbletonExport.X").
------------------------------------------------------------------------------------------------------------------------

return function(Name)
    local Errors = {}
    for _, Path in ipairs({ "Scripts/Shared/AbletonExport/" .. Name, "AbletonExport." .. Name }) do
        local Ok, Module = pcall(require, Path)
        if Ok then return Module end
        Errors[#Errors + 1] = tostring(Module)
    end
    error("AbletonExport: cannot load " .. Name .. ":\n" .. table.concat(Errors, "\n"))
end
