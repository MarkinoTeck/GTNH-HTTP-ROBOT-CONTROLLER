-- lib/ae2parts.lua

local component = require("component")

local ae2parts = {}

local SIDE_NAMES = {"down", "up", "north", "south", "west", "east"}

local BUS_NAMES = {
    me_exportbus = true,
    me_importbus = true,
    fluid_exportbus = true,
    fluid_importbus = true,
    me_storagebus = true,
    fluid_storagebus = true,
}

local P2P_NAMES = {p2p = true}

local ALL_NAMES = {
    me_exportbus = true,
    me_importbus = true,
    fluid_exportbus = true,
    fluid_importbus = true,
    me_storagebus = true,
    fluid_storagebus = true,
    p2p = true,
}

local function newBlocks(before, names)
    local list = {}
    for addr, name in component.list() do
        if not before[addr] and names[name] then
            list[#list + 1] = {proxy = component.proxy(addr), name = name}
        end
    end
    return list
end

local function busType(direction, kind)
    return (kind == "fluid" and "PartFluid" or "Part") .. direction .. "Bus"
end

local function busKind(filters, compName)
    if filters[1] then
        return filters[1].filter.damage ~= nil and "item" or "fluid"
    end
    return compName:find("^fluid_") and "fluid" or "item"
end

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
                side    = SIDE_NAMES[side + 1],
                type    = busType(direction, kind),
                slots   = size,
                filters = filters,
            }
        end
    end
end

local function withMFU(fn, offset)
    local mfuAddr = component.list("mfu")()
    if not mfuAddr then return nil, "no MFU" end
    local mfu = component.proxy(mfuAddr)

    local o = offset or {0, -1, 0}
    mfu.unbind()
    local before = {}
    for addr in component.list() do before[addr] = true end

    local ok, err = mfu.bind(o[1], o[2], o[3])
    if not ok then return nil, "MFU bind failed: " .. tostring(err) end

    local okRun, res, reason = pcall(function()
        os.sleep(0.1)
        return fn(before)
    end)

    mfu.unbind()

    if not okRun then return nil, "failed: " .. tostring(res) end
    return res, reason
end

local function withBlock(fn, names, offset)
    return withMFU(function(before)
        local target = newBlocks(before, names or BUS_NAMES)[1]
        if not target then return nil, "block not found" end
        return fn(target.proxy, target.name)
    end, offset)
end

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

local function setOne(bus, direction, side, slot, filter)
    local okCall, res = pcall(bus["set" .. direction .. "Configuration"], side, slot, filter)
    if not okCall then return false, tostring(res) end
    return res == true
end

function ae2parts.setFilter(direction, side, slot, spec)
    return withBlock(function(bus)
        return setOne(bus, direction, side, slot, parseSpec(spec))
    end)
end

function ae2parts.setFilters(entries)
    return withBlock(function(bus)
        local results = {}
        for i, e in ipairs(entries) do
            local ok, reason = setOne(bus, e.direction, e.side, e.slot or 1, e.filter or parseSpec(e.spec))
            results[i] = {ok = ok, reason = reason}
        end
        return results
    end)
end

-- P2P tunnels ---------------------------------------------------------------
local function p2pCall(p2p, method, ...)
    local ok, res = pcall(p2p[method], ...)
    if not ok then return nil, tostring(res) end
    return res
end

local P2P_TYPE = {
    me             = "PartP2PTunnelME",
    item           = "PartP2PItems",
    fluid          = "PartP2PLiquids",
    redstone       = "PartP2PRedstone",
    rf             = "PartP2PRFPower",
    light          = "PartP2PLight",
    opencomputers  = "PartP2POpenComputers",
    gt_eu          = "PartP2PGT5Power",
    me_interface   = "PartP2PInterface",
    sound          = "PartP2PSound",
}

local function collectP2P(p2p, found)
    for side = 0, 5 do
        local kind = p2pCall(p2p, "getTunnelType", side)
        local ptype = type(kind) == "string" and P2P_TYPE[kind]
        if ptype then
            found[#found + 1] = {
                side      = SIDE_NAMES[side + 1],
                type      = ptype,
                frequency = p2pCall(p2p, "getFrequency", side),
                is_output = p2pCall(p2p, "isOutput", side),
            }
        end
    end
end

function ae2parts.readParts()
    return withMFU(function(before)
        local parts = {}
        for _, b in ipairs(newBlocks(before, ALL_NAMES)) do
            if b.name == "p2p" then
                collectP2P(b.proxy, parts)
            else
                readDirection(b.proxy, b.name, "Export", parts)
                readDirection(b.proxy, b.name, "Import", parts)
                readDirection(b.proxy, b.name, "Storage", parts)
            end
        end
        return parts
    end)
end

function ae2parts.setP2PFrequency(side, freq)
    return withBlock(function(p2p)
        local res, reason = p2pCall(p2p, "setFrequency", side, freq)
        if res == nil then return false, reason end
        return res == true
    end, P2P_NAMES)
end

function ae2parts.setP2P(side, isOutput, freq, offset)
    return withBlock(function(p2p)
        local res, reason = p2pCall(p2p, "setOutput", side, isOutput)
        if res ~= true then
            return false, "setOutput: " .. tostring(reason or "rejected")
        end
        res, reason = p2pCall(p2p, "setFrequency", side, freq)
        if res ~= true then
            return false, "setFrequency: " .. tostring(reason or "rejected")
        end
        return true
    end, P2P_NAMES, offset)
end

ae2parts.withBlock = withBlock

return ae2parts
