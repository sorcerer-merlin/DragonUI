-- MediEvil Ages: fog overlays read from the client instead of a generated list.
-- The MediEvil client's GetAllMapOverlays(mapFile) returns every overlay of a world map straight from its
-- WorldMapOverlay.dbc, so any zone Patch-Z adds gets fog with no regenerating. Loads after fogdata.lua: it
-- empties the stock list and answers each map on first use, packed the way fog.lua reads it
-- (width + height * 2^10 + offsetX * 2^20 + offsetY * 2^30). A client without the function keeps fogdata.lua.

local addon = select(2, ...)
local WM = addon.WorldMap

if type(GetAllMapOverlays) ~= "function" then return end

local FogData = WM.FogData
for mapFile in pairs(FogData) do FogData[mapFile] = nil end

setmetatable(FogData, {
    __index = function(t, mapFile)
        if type(mapFile) ~= "string" then return nil end
        local overlays = {}
        for _, o in ipairs(GetAllMapOverlays(mapFile)) do
            overlays[o.name:upper()] = o.width + o.height * 1024 + o.offsetX * 1048576 + o.offsetY * 1073741824
        end
        rawset(t, mapFile, overlays)
        return overlays
    end,
})
