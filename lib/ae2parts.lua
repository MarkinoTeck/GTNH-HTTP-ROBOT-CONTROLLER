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
    local ok, res, reason = pcall(p2p[method], ...)
    if not ok then return nil, tostring(res) end
    return res, reason
end

local P2P_TYPE = {
    tunnelme              = "PartP2PTunnelME",
    items                 = "PartP2PItems",
    liquids               = "PartP2PLiquids",
    redstone              = "PartP2PRedstone",
    rfpower               = "PartP2PRFPower",
    ic2power              = "PartP2PIC2Power",
    light                 = "PartP2PLight",
    opencomputers         = "PartP2POpenComputers",
    gt5power              = "PartP2PGT5Power",
    pressure              = "PartP2PPressure",
    sound                 = "PartP2PSound",
    interface             = "PartP2PInterface",
    partfluidp2pinterface = "PartFluidP2PInterface",
}

local function collectP2P(p2p, found)
    for side = 0, 5 do
        local kind = p2pCall(p2p, "getP2PType", side)
        local ptype = type(kind) == "string" and P2P_TYPE[kind]
        if ptype then
            found[#found + 1] = {
                side      = SIDE_NAMES[side + 1],
                type      = ptype,
                frequency = p2pCall(p2p, "getP2PFrequency", side),
                is_output = p2pCall(p2p, "isP2POutput", side),
                name      = p2pCall(p2p, "getP2PName", side),
            }
        end
    end
end

function ae2parts.readParts()
    return withMFU(function(before)
        local parts = {}
        for _, b in ipairs(newBlocks(before, ALL_NAMES)) do
            if b.proxy.getP2PType then collectP2P(b.proxy, parts) end
            if b.name ~= "p2p" then
                readDirection(b.proxy, b.name, "Export", parts)
                readDirection(b.proxy, b.name, "Import", parts)
                readDirection(b.proxy, b.name, "Storage", parts)
            end
        end
        return parts
    end)
end

local function unbind(p2p, side)
    local res, reason = p2pCall(p2p, "unbindP2P", side)
    if res ~= true then return false, "unbindP2P: " .. tostring(reason or "rejected") end
    return true
end

local function applyP2P(p2p, side, isOutput, freq)
    if freq == 0 then return unbind(p2p, side) end

    if isOutput then
        local res, reason = p2pCall(p2p, "setP2POutput", side, freq)
        if res ~= true then return false, "setP2POutput: " .. tostring(reason or "rejected") end
        return true
    end

    local old = p2pCall(p2p, "getP2PFrequency", side)
    local relink = p2pCall(p2p, "isP2POutput", side) == false and old ~= 0 and old ~= freq
    if relink then
        local ok, reason = unbind(p2p, side)
        if not ok then return false, reason end
    end

    local res, reason = p2pCall(p2p, "setP2PInput", side, freq)
    if res ~= freq then
        if relink then p2pCall(p2p, "setP2PInput", side, old) end
        return false, "setP2PInput: " .. tostring(reason or "rejected")
    end
    return true
end

local function withP2P(fn, offset)
    return withBlock(function(p2p)
        if not p2p.getP2PType then return false, "no P2P tunnel" end
        return fn(p2p)
    end, ALL_NAMES, offset)
end

function ae2parts.setP2PFrequency(side, freq)
    return withP2P(function(p2p)
        return applyP2P(p2p, side, p2pCall(p2p, "isP2POutput", side), freq)
    end)
end

function ae2parts.setP2P(side, isOutput, freq, offset)
    return withP2P(function(p2p)
        return applyP2P(p2p, side, isOutput, freq)
    end, offset)
end

ae2parts.withBlock = withBlock

function ae2parts.withMethod(method, fn, offset)
    return withMFU(function(before)
        for addr in component.list() do
            if not before[addr] and component.methods(addr)[method] ~= nil then
                return fn(component.proxy(addr))
            end
        end
        return nil, "block not found"
    end, offset)
end

return ae2parts
