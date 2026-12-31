local ae2parts = require("lib/ae2parts")

local gtparts = {}

local GT_NAMES = {outputbus = true, outputhatch = true}

function gtparts.readFilter()
    return ae2parts.withBlock(function(block, name)
        local ok, filter = pcall(block.getFilter)
        if not ok then return nil, tostring(filter) end
        if type(filter) ~= "table" or not filter.name then
            return nil, "no filter"
        end
        if name == "outputbus" then
            return {kind = "item", name = filter.name, damage = filter.damage or 0}
        end
        return {kind = "fluid", name = filter.name, amount = filter.amount or 1}
    end, GT_NAMES)
end

function gtparts.setFilter(entry)
    if not entry or not entry.name then return false, "no filter" end

    local stack
    if entry.kind == "fluid" then
        stack = {name = entry.name, amount = entry.amount or 1000}
    else
        stack = {name = entry.name, damage = entry.damage or 0, size = 1}
    end

    return ae2parts.withBlock(function(block)
        local ok, res = pcall(block.setFilter, stack)
        if not ok then return false, tostring(res) end
        return res ~= false
    end, GT_NAMES)
end

function gtparts.readCircuit()
    return ae2parts.withMethod("getCircuitConfiguration", function(block)
        local ok, res = pcall(block.getCircuitConfiguration)
        if not ok then return nil, tostring(res) end
        return res
    end)
end

function gtparts.setCircuit(number)
    return ae2parts.withMethod("setCircuitConfiguration", function(block)
        local ok, res = pcall(block.setCircuitConfiguration, number)
        if not ok then return false, tostring(res) end
        return res == true
    end)
end

local STOCK_NAMES = {me_inputbus = true}
local STOCK_SLOTS = 16

function gtparts.readStocking()
    return ae2parts.withBlock(function(block)
        local list = {}
        for slot = 1, STOCK_SLOTS do
            local ok, cfg = pcall(block.getConfiguration, slot)
            if ok and type(cfg) == "table" and cfg.name then
                table.insert(list, {index = slot, name = cfg.name, damage = cfg.damage or 0})
            end
        end
        return list
    end, STOCK_NAMES)
end

function gtparts.setStockingSlot(entry)
    if not entry or not entry.index or not entry.name then return false, "no slot" end

    return ae2parts.withBlock(function(block)
        local ok, res = pcall(block.setConfiguration, entry.index,
            {name = entry.name, damage = entry.damage or 0, size = 1})
        if not ok then return false, tostring(res) end
        return true
    end, STOCK_NAMES)
end

return gtparts
