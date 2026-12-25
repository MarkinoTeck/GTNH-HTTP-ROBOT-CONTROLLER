-- lib/ae2filters.lua
-- Reads the filters of every AE2 import/export bus (item and fluid) on the block below the robot.
-- The block is reached through an MFU bound to it (offset 0,-1,0 from the robot).
-- Filters are indexed by the side of the block the bus is on (sides.down .. sides.east = 0..5).

local component = require("component")

local AE2Filters = {}

local SIDE_NAMES = {"down", "up", "north", "south", "west", "east"}

-- The block shows up as ONE component, whatever buses it has: its methods are merged
-- and it takes the name of just one driver (it can even be "me_storagebus").
-- So it can't be searched by name: it is the component that appears after bind.
local function findBlock(before)
    for addr, name in component.list() do
        if not before[addr] then
            local proxy = component.proxy(addr)
            if proxy.getExportSlotSize or proxy.getImportSlotSize then
                return proxy, name
            end
        end
    end
end

-- Item filters have a "damage" field, fluid ones don't. With no filters set,
-- fall back to the component name (only a guess).
local function busKind(filters, compName)
    if filters[1] then
        return filters[1].filter.damage ~= nil and "item" or "fluid"
    end
    return compName:find("^fluid_") and "fluid" or "item"
end

-- Reads the buses of one direction ("Export" or "Import") on all six sides.
local function readDirection(bus, compName, direction, found)
    for side = 0, 5 do
        local okSize, size = pcall(bus["get" .. direction .. "SlotSize"], side)
        -- no bus on this side gives an error (or 0 slots): skip it
        if okSize and type(size) == "number" and size > 0 then
            local filters = {}
            for slot = 1, size do
                local okF, filter = pcall(bus["get" .. direction .. "Configuration"], side, slot)
                if okF and filter ~= nil then
                    filters[#filters + 1] = {slot = slot, filter = filter}
                end
            end
            local kind = busKind(filters, compName)
            found[#found + 1] = {
                bus       = (kind == "fluid" and "fluid_" or "me_") .. direction:lower() .. "bus",
                direction = direction:lower(),
                kind      = kind,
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

    mfu.unbind() -- a leftover binding would hide the block from findBlock
    local before = {}
    for addr in component.list() do before[addr] = true end

    -- AE2 bus drivers ignore the side argument of bind: one bind sees all six sides
    local ok, err = mfu.bind(0, -1, 0)
    if not ok then return nil, "MFU bind failed: " .. tostring(err) end

    local found = {}
    local okRead, readErr = pcall(function()
        os.sleep(0.1) -- the new component is listed from the next tick
        local bus, compName = findBlock(before)
        if not bus then return end
        readDirection(bus, compName, "Export", found)
        readDirection(bus, compName, "Import", found)
    end)

    mfu.unbind()

    if not okRead then return nil, "read failed: " .. tostring(readErr) end
    return found
end

return AE2Filters
