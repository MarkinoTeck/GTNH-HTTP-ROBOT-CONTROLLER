local component = require("component")
local robot = require("robot")
local sides = require("sides")
local ae2parts = require("lib/ae2parts")
local gtparts = require("lib/gtparts")

local Scanlib = {}
Scanlib.__index = Scanlib

-- Ottiene geolyzer se disponibile
local function getGeolyzer()
    if component.isAvailable("geolyzer") then
    ---@diagnostic disable-next-line: undefined-field
        return component.geolyzer
    end
    return nil
end

local function isAE2Multipart(blockId, result)
    if result.ae2sides then return true end
    local name = string.lower(tostring(blockId or ""):gsub("%s", ""))
    return string.find(name, "appliedenergistics", 1, true) ~= nil and string.find(name, "cablebus", 1, true) ~= nil
end

-- Scansiona il blocco sotto
function Scanlib.scanBlockBelow(robotPos)
    local gz = getGeolyzer()
    local block_info = {
        pos = {
            x = robotPos.x,
            y = robotPos.y - 1,
            z = robotPos.z
        },
        block_id = "minecraft:air",
        block_damage = 0,
        facing = nil
    }

    if not gz then
        print("Warning: Geolyzer not available")
        return block_info
    end

    local success, result = pcall(function()
        return gz.analyze(sides.bottom)
    end)

    if success and result then
        print("=== GEOLYZER ANALYZE RESULT ===")

        local function printData(tbl, indent)
            indent = indent or ""
            for k, v in pairs(tbl) do
                if type(v) == "table" then
                    print(indent .. k .. " = {")
                    printData(v, indent .. "  ")
                    print(indent .. "}")
                else
                    print(indent .. k .. " = " .. tostring(v))
                end
            end
        end

        printData(result)

        print("==============================")

        local blockId = result.name or result.id
        if blockId and blockId ~= "minecraft:air" and blockId ~= "air" then
            block_info.block_id = blockId
            block_info.block_damage = result.metadata or 0
            if result.gtMetaId then
                block_info.gtMetaId = result.gtMetaId
            end
            if isAE2Multipart(blockId, result) then
                local parts, partsErr = ae2parts.readParts()
                if parts and #parts > 0 then
                    block_info.ae2parts = parts
                    print("AE2 parts found: " .. #parts)
                elseif not parts then
                    print("AE2 parts not read: " .. tostring(partsErr))
                end
            end

            if string.find(string.lower(tostring(blockId)), "gregtech", 1, true) then
                local gtFilter, gtErr = gtparts.readFilter()
                if gtFilter then
                    block_info.gtFilter = gtFilter
                    print("GT filter: " .. gtFilter.kind .. " " .. gtFilter.name)
                elseif gtErr then
                    print("GT filter not read: " .. tostring(gtErr))
                end
                local stock = gtparts.readStocking()
                if stock and #stock > 0 then
                    block_info.gtStocking = stock
                    print("GT stocking slots: " .. #stock)
                end
                local circuit, circErr = gtparts.readCircuit()
                if type(circuit) == "number" then
                    block_info.gtCircuit = circuit
                    print("GT circuit: " .. circuit)
                elseif circErr then
                    print("GT circuit not read: " .. tostring(circErr))
                end
            end

            print("Block: " .. blockId .. "/" .. (result.metadata or 0) .. " (hardness: " .. (result.hardness or "?") .. ")")

            if result.facing then
                block_info.facing = result.facing
            end

            if result.sensorInformation then
                print("SensorInfo: " .. tostring(result.sensorInformation))
                local sensorLines = {}
                for line in string.gmatch(tostring(result.sensorInformation) .. "\n", "(.-)\n") do
                    table.insert(sensorLines, line)
                end
                block_info.sensorInfo = sensorLines
            end
        end
    else
        print("Error analyzing block: " .. tostring(result))
        local okDetect, solid = pcall(robot.detectDown)
        local gtFilter, gtErr = gtparts.readFilter()
        if gtFilter then
            block_info.block_id = "unknown"
            block_info.gtFilter = gtFilter
            print("GT filter (geolyzer nil, detectDown=" .. tostring(okDetect and solid) .. "): " .. gtFilter.kind .. " " .. gtFilter.name)
        elseif okDetect and solid then
            block_info.block_id = "unknown"
            print("Block below is solid but geolyzer returned nothing: marked as unknown")
            print("GT filter not read: " .. tostring(gtErr))
        end
        local stock = gtparts.readStocking()
        if stock and #stock > 0 then
            block_info.gtStocking = stock
            print("GT stocking slots (geolyzer nil): " .. #stock)
        end
        -- Circuito ghost anche in questo ramo, se il blocco sotto è solido
        local circuit, circErr = gtparts.readCircuit()
        if type(circuit) == "number" then
            block_info.gtCircuit = circuit
            print("GT circuit (geolyzer nil): " .. circuit)
        elseif circErr and okDetect and solid then
            print("GT circuit not read: " .. tostring(circErr))
        end
    end

    return block_info
end

-- Scansiona e rompi il blocco sotto
function Scanlib.scanAndBreakBelow(robotPos, toolSlot, wrenchSlot)
    toolSlot = toolSlot or 1
    wrenchSlot = wrenchSlot or 2  -- slot opzionale per wrench

    -- Prima scansiona
    local blockInfo = Scanlib.scanBlockBelow(robotPos)

    -- Se non è aria, prova a romperlo
    if blockInfo.block_id ~= "minecraft:air" and blockInfo.block_id ~= "air" then
        print("Attempting to break: " .. blockInfo.block_id .. "/" .. blockInfo.block_damage)

        local previousSlot = robot.select()

        -- tool slot
        robot.select(toolSlot)

        -- Prova a rompere (max 15 tentativi)
        local maxAttempts = 15
        local broken = false
        local lastReason = nil

        for attempt = 1, maxAttempts do
            local success, reason = robot.swingDown()
            lastReason = reason

            -- Verifica se il blocco è ancora lì
            local stillThere = robot.detectDown()
            if not stillThere then
                broken = true
                print("Block broken after " .. attempt .. " swing(s)")
                break
            end

            -- Se riceve "block" significa che non può rompere questo blocco
            if reason == "block" then
                -- Continua a provare per qualche tentativo (potrebbe essere questione di tempo)
                if attempt > 5 then
                    print("Cannot break this block (wrong tool or too hard)")
                    break
                end
            end

            os.sleep(0.15)
        end

        if not broken then
            print("FAILED to break block after " .. maxAttempts .. " attempts")
            print("Last reason: " .. (lastReason or "unknown"))
            print("Block ID: " .. blockInfo.block_id)

            robot.select(previousSlot)
            return blockInfo, false, "unbreakable"
        end

        -- Raccogli gli item
        os.sleep(0.3)
        for i = 1, 5 do
            robot.suckDown()
            os.sleep(0.1)
        end

        robot.select(previousSlot)
        print("Successfully broke: " .. blockInfo.block_id)
        return blockInfo, true, "broken"
    end

    print("Air block - skipping")
    return blockInfo, false, "air"
end

return Scanlib
