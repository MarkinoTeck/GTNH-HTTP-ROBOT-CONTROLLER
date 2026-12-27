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

return gtparts
