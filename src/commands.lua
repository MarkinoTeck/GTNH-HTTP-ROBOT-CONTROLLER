-- src/commands.lua

local robot_api    = require("robot")
local HttpClient    = require("lib/httpclient")
local Navlib        = require("lib/navlib")
local JsonEncode    = require("lib/jsonEncode")
local ae2_wireless  = require("lib/ae2")
local Scanlib       = require("lib/scanlib")
local ae2parts    = require("lib/ae2parts")
local gtparts     = require("lib/gtparts")
local inventoryData = require("lib/inventoryData")
local Logger        = require("lib/logger")
local Sender        = require("lib/sender")
local RobotUtils    = require("lib/robot_utils")

local Commands      = {}
local conf

function Commands.init(config)
    conf = config
end

local MOVE_HANDLERS = {
    forward  = function() return robot_api.forward() end,
    backward = function() return robot_api.back() end,
    up       = function() return robot_api.up() end,
    down     = function() return robot_api.down() end,
    left     = function()
        robot_api.turnLeft()
        return true
    end,
    right    = function()
        robot_api.turnRight()
        return true
    end,
}

function Commands.move(direction)
    local handler = MOVE_HANDLERS[direction]
    if not handler then
        Logger.error("Unknown move direction: " .. tostring(direction))
        return
    end

    local moved, reason = handler()

    if not moved then
        Logger.error("Movement failed: " .. direction .. " | reason: " .. tostring(reason))
        if reason == "entity" then
            Sender.touchingEntities()
        else
            Sender.blocksRadius(5)
            Sender.touchingBlocks()
        end
        Sender.error("obstacleFound")
    end
end

local STATUS_MESSAGES = {
    air         = "Air block",
    broken      = "Block broken",
    wrenched    = "Machine wrenched",
    unbreakable = "UNBREAKABLE BLOCK - Check tool! (continuing anyway)",
}

function Commands.scanAndBreak(scan_id, target_x, target_y, target_z)
    local pos = Navlib.getPosition()

    print("=== SCAN AND BREAK ===")
    print("Target:  " .. target_x .. "," .. target_y .. "," .. target_z)
    print("Current: " .. pos.x .. "," .. pos.y .. "," .. pos.z)

    if pos.x ~= target_x or pos.y ~= (target_y + 1) or pos.z ~= target_z then
        print("ERROR: Wrong position!")
        Sender.error("wrongPosition")
    else
        -- slot 1 = pickaxe/tool, slot 2 = optional wrench, not inplemented yet
        local blockInfo, _, status = Scanlib.scanAndBreakBelow(
            { x = pos.x, y = pos.y, z = pos.z },
            1, 2
        )

        local payload = JsonEncode.encode({
            mc_id   = conf:get("id"),
            scan_id = scan_id,
            block   = blockInfo,
        })
        local _, err = HttpClient.post(conf:get("ip") .. "/scanBlock", payload)
        if err then
            print("Error sending data: " .. err)
        else
            print("Position marked as scanned")
            if blockInfo.block_id == "minecraft:air" then
                Sender.scanBlocksRadius(scan_id, 5)
            end
        end

        local msg = STATUS_MESSAGES[status]
        if msg then
            print(msg)
        elseif status == "no_tool" then
            print("✗ ERROR: No tool found!")
            Sender.error("noTool")
        end
    end

    print("======================")
    Sender.inventoryData()
end

function Commands.breakdown()
    local success, reason = robot_api.swingDown()
    if success then
        os.sleep(0.3)
        for i = 1, 5 do
            robot_api.suckDown()
            os.sleep(0.1)
        end
    end
end

function Commands.getItem(itemName, count, slot)
    print(itemName .. " " .. count)
    local _, err = ae2_wireless:takeItem(itemName, tonumber(count), tonumber(slot))
    if err then print(err) end
    Sender.inventoryData()
end

function Commands.checkItem(itemName, slot)
    local quantity, name = ae2_wireless:checkItem(itemName, tonumber(slot))
    if not quantity then
        Logger.error("checkItem failed: " .. tostring(name))
        return
    end
    Sender.message("ae2-quantity", quantity, name)
end

function Commands.equip()
    inventoryData.equip()
    Sender.inventoryData()
end

local function resolveAndLog(label, placeFunc, parts)
    local desiredFacing = parts[2] or (label == "placeup" and "up" or "down")
    local posData       = Navlib.getPosition()
    local robotFacing   = posData.facing
    local side          = RobotUtils.getRelativeSide(robotFacing, desiredFacing)

    Logger.error("facing: " .. robotFacing .. " side: " .. side .. " command: " .. (parts[2] or "(nil)") .. ", " .. desiredFacing)
    print("facing: " .. robotFacing .. " side: " .. side .. " command: " .. (parts[2] or "(nil)") .. ", " .. desiredFacing)

    local done, err = placeFunc(side, true)
    if not done and err then print(err) end
    if done then Sender.touchingBlocks() end
    Sender.inventoryData()
end

function Commands.placeDown(parts)
    resolveAndLog("placedown", robot_api.placeDown, parts)
end

function Commands.placeInFront(parts)
    resolveAndLog("placeInFront", robot_api.place, parts)
end

function Commands.placeUp(parts)
    resolveAndLog("placeup", robot_api.placeUp, parts)
end

function Commands.use(parts)
    local desiredFacing = parts[2] or "down"
    local posData       = Navlib.getPosition()
    local robotFacing   = posData.facing
    local side          = RobotUtils.getRelativeSide(robotFacing, desiredFacing)

    Logger.error("facing: " .. robotFacing .. " side: " .. side .. " command: " .. parts[2] .. ", " .. desiredFacing)
    print("facing: " .. robotFacing .. " side: " .. side .. " command: " .. parts[2] .. ", " .. desiredFacing)

    local done, output = robot_api.use(side, parts[3] == "true")
    if not done and output then
        print(output)
    elseif done then
        print("done? " .. tostring(output))
    end
end

-- AE2 filters ---------------------------------------------------------------

local SIDE_BY_NAME = {down = 0, up = 1, north = 2, south = 3, west = 4, east = 5}

function Commands.filters(parts)
    local entries = {}
    for i = 2, #parts - 5, 6 do
        local side = SIDE_BY_NAME[parts[i + 1]]
        local kind = parts[i + 3]
        local id = tonumber(parts[i + 4])
        local value = tonumber(parts[i + 5]) or 0
        local filter = nil
        if kind == "fluid" then
            filter = {id = id, amount = value, size = value}
        elseif kind == "item" then
            filter = {id = id, damage = value, size = 1}
        end
        if side then
            entries[#entries + 1] = {
                direction = parts[i]:lower() == "import" and "Import" or "Export",
                side      = side,
                slot      = tonumber(parts[i + 2]) or 1,
                filter    = filter,
            }
        else
            Logger.error("filters: unknown side " .. tostring(parts[i + 1]))
        end
    end

    if #entries == 0 then
        print("filters: nothing to apply")
        return
    end

    local results, reason = ae2parts.setFilters(entries)
    if not results then
        Logger.error("filters failed: " .. tostring(reason))
        return
    end
    local done = 0
    for i, r in ipairs(results) do
        if r.ok then
            done = done + 1
        else
            Logger.error("filter " .. i .. " failed: " .. tostring(r.reason))
        end
    end
    print("filters applied: " .. done .. "/" .. #entries)
end

function Commands.setFilter(parts)
    local direction = (parts[2] or ""):lower() == "import" and "Import" or "Export"
    local side = SIDE_BY_NAME[parts[3] or ""]
    if not side then
        Logger.error("setFilter: unknown side " .. tostring(parts[3]))
        return
    end
    local ok, reason = ae2parts.setFilter(direction, side, tonumber(parts[4]) or 1, parts[5])
    if ok then
        print("filter set: " .. direction .. " " .. parts[3] .. " slot " .. tostring(parts[4]))
    else
        Logger.error("setFilter failed: " .. tostring(reason))
    end
end

-- P2P tunnels ---------------------------------------------------------------
function Commands.p2pRead()
    local found, reason = ae2parts.readParts()
    if not found then
        Logger.error("p2pread failed: " .. tostring(reason))
        return
    end
    local count = 0
    for _, t in ipairs(found) do
        if t.frequency ~= nil then
            count = count + 1
            print(string.format("p2p %s %s freq=%s output=%s",
                t.side, t.type, tostring(t.frequency), tostring(t.is_output)))
        end
    end
    if count == 0 then print("p2p: no tunnels") end
end

function Commands.p2pFrequency(parts)
    local side = SIDE_BY_NAME[parts[2] or ""]
    local freq = tonumber(parts[3])
    if not side or not freq then
        Logger.error("p2pfreq: bad arguments")
        return
    end
    local ok, reason = ae2parts.setP2PFrequency(side, freq)
    if ok then
        print("p2p frequency set: " .. parts[2] .. " = " .. tostring(freq))
    else
        Logger.error("p2pfreq failed: " .. tostring(reason))
    end
end

function Commands.p2pSet(parts)
    local side = SIDE_BY_NAME[parts[2] or ""]
    local role = parts[3]
    local freq = tonumber(parts[4])
    local tx, ty, tz = tonumber(parts[5]), tonumber(parts[6]), tonumber(parts[7])
    if not side or (role ~= "input" and role ~= "output") or not freq or freq == 0
        or not tx or not ty or not tz then
        Logger.error("p2pset: bad arguments")
        return
    end
    local pos = Navlib.getPosition()
    local offset = {tx - pos.x, ty - pos.y, tz - pos.z}
    local ok, reason = ae2parts.setP2P(side, role == "output", freq, offset)
    if ok then
        print("p2p set: " .. parts[2] .. " " .. role .. " freq " .. tostring(freq))
    else
        Logger.error("p2pset failed: " .. tostring(reason))
    end
end

-- GregTech output filters ---------------------------------------------------
-- gtfilter,<item|fluid>,<name>,<damage|amount>
function Commands.gtFilter(parts)
    local kind = parts[2]
    local name = parts[3]
    local value = tonumber(parts[4]) or 0
    if (kind ~= "item" and kind ~= "fluid") or not name or name == "" then
        Logger.error("gtfilter: bad arguments")
        return
    end
    local entry
    if kind == "fluid" then
        entry = {kind = kind, name = name, amount = value}
    else
        entry = {kind = kind, name = name, damage = value}
    end
    local ok, reason = gtparts.setFilter(entry)
    if ok then
        print("gt filter set: " .. kind .. " " .. name)
    else
        Logger.error("gtfilter failed: " .. tostring(reason))
    end
end

-- gtstock,<slot 1-16>,<name>,<damage>
function Commands.gtStock(parts)
    local index = tonumber(parts[2])
    local name = parts[3]
    local damage = tonumber(parts[4]) or 0
    if not index or not name or name == "" then
        Logger.error("gtstock: bad arguments")
        return
    end
    local ok, reason = gtparts.setStockingSlot({index = index, name = name, damage = damage})
    if ok then
        print("gt stocking slot " .. index .. " set: " .. name)
    else
        Logger.error("gtstock failed: " .. tostring(reason))
    end
end

-- gtcircuit,<0-24>  (0 = rimuove il circuito)
function Commands.gtCircuit(parts)
    local number = tonumber(parts[2])
    if not number or number < 0 or number > 24 or number % 1 ~= 0 then
        Logger.error("gtcircuit: bad arguments")
        return
    end
    local ok, reason = gtparts.setCircuit(number)
    if ok then
        print("gt circuit set: " .. number)
    else
        Logger.error("gtcircuit failed: " .. tostring(reason))
    end
end

return Commands
