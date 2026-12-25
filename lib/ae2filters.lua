-- lib/ae2filters.lua
-- Reads and sets the filters of AE2 import/export buses (item and fluid) on the block below the robot.
-- The block is reached through an MFU bound to it (offset 0,-1,0 from the robot).
-- Faces are indexed as sides.down .. sides.east = 0..5.

local component = require("component")

local AE2Filters = {}

local SIDE_NAMES = {"down", "up", "north", "south", "west", "east"}

-- Names a bus block can expose.
local BUS_NAMES = {
    me_exportbus = true,
    me_importbus = true,
    fluid_exportbus = true,
    fluid_importbus = true,
}

-- The block is the first new component (absent before the bind) with a bus name.
local function findBlock(before)
    for addr, name in component.list() do
        if not before[addr] and BUS_NAMES[name] then
            return component.proxy(addr), name
        end
    end
end

-- Item filters have a "damage" field, fluid ones don't.
-- With no filters, fall back to the component name (a guess).
local function busKind(filters, compName)
    if filters[1] then
        return filters[1].filter.damage ~= nil and "item" or "fluid"
    end
    return compName:find("^fluid_") and "fluid" or "item"
end

-- Reads the buses of one direction ("Export" or "Import") on all six faces.
local function readDirection(bus, compName, direction, found)
    for side = 0, 5 do
        local okSize, size = pcall(bus["get" .. direction .. "SlotSize"], side)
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

-- Binds the MFU to the block, runs fn(bus, compName), then always unbinds.
-- Returns fn's results, or nil and a reason.
local function withBlock(fn)
    local mfuAddr = component.list("mfu")()
    if not mfuAddr then return nil, "no MFU" end
    local mfu = component.proxy(mfuAddr)

    mfu.unbind() -- a leftover binding would hide the block
    local before = {}
    for addr in component.list() do before[addr] = true end

    -- One bind sees all six faces
    local ok, err = mfu.bind(0, -1, 0)
    if not ok then return nil, "MFU bind failed: " .. tostring(err) end

    local okRun, res, reason = pcall(function()
        os.sleep(0.1) -- the new component is listed from the next tick
        local bus, compName = findBlock(before)
        if not bus then return nil, "block not found" end
        return fn(bus, compName)
    end)

    mfu.unbind()

    if not okRun then return nil, "failed: " .. tostring(res) end
    return res, reason
end

-- Parses a filter string into the table the bus expects.
--   "minecraft:stone"          -> item, damage 0
--   "minecraft:stone:3"        -> item, damage 3
--   "item:minecraft:stone:3"   -> same as above
--   "fluid:water"              -> fluid, 1000 mB
--   "fluid:water:500"          -> fluid, 500 mB
--   nil or ""                  -> nil (clears the slot)
local function parseSpec(spec)
    if spec == nil or spec == "" then return nil end

    local kind, rest = spec:match("^(%a+):(.+)$")
    if kind ~= "item" and kind ~= "fluid" then
        kind, rest = "item", spec
    end

    local base, num = rest:match("^(.-):(%d+)$")
    if not base then base = rest end

    if kind == "fluid" then
        local amount = tonumber(num) or 1000
        return {name = base, amount = amount, size = amount}
    end
    return {name = base, damage = tonumber(num) or 0, size = 1}
end

-- Sets one filter. direction is "Export" or "Import", side 0..5, slot starts at 1.
local function setOne(bus, direction, side, slot, filter)
    local okCall, res = pcall(bus["set" .. direction .. "Configuration"], side, slot, filter)
    if not okCall then return false, tostring(res) end
    return res == true
end

-- Returns the list of buses found on the block below, or nil and a reason.
function AE2Filters.readAll()
    return withBlock(function(bus, compName)
        local found = {}
        readDirection(bus, compName, "Export", found)
        readDirection(bus, compName, "Import", found)
        return found
    end)
end

-- Sets one filter on the block below.
-- Example: AE2Filters.setFilter("Export", 5, 1, "fluid:water")
-- Returns true, or false and a reason.
function AE2Filters.setFilter(direction, side, slot, spec)
    return withBlock(function(bus)
        return setOne(bus, direction, side, slot, parseSpec(spec))
    end)
end

-- Sets many filters with a single bind.
-- entries = { {direction="Export", side=5, slot=1, spec="fluid:water"}, ... }
-- Returns a list with one {ok, reason} per entry.
function AE2Filters.setFilters(entries)
    return withBlock(function(bus)
        local results = {}
        for i, e in ipairs(entries) do
            local ok, reason = setOne(bus, e.direction, e.side, e.slot or 1, e.filter or parseSpec(e.spec))
            results[i] = {ok = ok, reason = reason}
        end
        return results
    end)
end

return AE2Filters
