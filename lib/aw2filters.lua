-- lib/ae2filters.lua
-- Reads the filters of every AE2 import/export bus (item and fluid) on the block below the robot.
-- The block is reached through an MFU bound to it (offset 0,-1,0 from the robot).
-- Filters are indexed by the side of the block the bus is on (sides.down .. sides.east = 0..5).

local component = require("component")
local sides     = require("sides")

local AE2Filters = {}

local BUS_TYPES = {
    {name = "me_exportbus",    direction = "Export", kind = "item"},
    {name = "me_importbus",    direction = "Import", kind = "item"},
    {name = "fluid_exportbus", direction = "Export", kind = "fluid"},
    {name = "fluid_importbus", direction = "Import", kind = "fluid"},
}

local SIDE_NAMES = {"down", "up", "north", "south", "west", "east"}

-- Reads all buses of one component type; the bus must be already bound.
local function readBusType(busType, found)
    local addr = component.list(busType.name)()
    if not addr then return end
    local bus = component.proxy(addr)

    for side = 0, 5 do
        local okSize, size = pcall(bus["get" .. busType.direction .. "SlotSize"], side)
        -- no bus on this side gives an error (or 0 slots): skip it
        if okSize and type(size) == "number" and size > 0 then
            local filters = {}
            for slot = 1, size do
                local okF, filter = pcall(bus["get" .. busType.direction .. "Configuration"], side, slot)
                if okF and filter ~= nil then
                    filters[#filters + 1] = {slot = slot, filter = filter}
                end
            end
            found[#found + 1] = {
                bus       = busType.name,
                direction = busType.direction:lower(),
                kind      = busType.kind,
                side      = side,
                side_name = SIDE_NAMES[side + 1],
                slots     = size,
                filters   = filters,
            }
        end
    end
end

-- Returns a list of buses found on the block below, or nil and a reason.
-- Always unbinds the MFU before returning, so the block can be broken afterwards.
function AE2Filters.readAll()
    local mfuAddr = component.list("mfu")()
    if not mfuAddr then return nil, "no MFU" end
    local mfu = component.proxy(mfuAddr)

    local ok, err = mfu.bind(0, -1, 0, sides.up)
    if not ok then return nil, "MFU bind failed: " .. tostring(err) end

    local found = {}
    local okRead, readErr = pcall(function()
        for _, busType in ipairs(BUS_TYPES) do
            readBusType(busType, found)
        end
    end)

    mfu.unbind()

    if not okRead then return nil, "read failed: " .. tostring(readErr) end
    return found
end

return AE2Filters
