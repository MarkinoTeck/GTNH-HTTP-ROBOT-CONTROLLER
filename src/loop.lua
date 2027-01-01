-- src/loop.lua
local HttpClient = require("lib/httpclient")
local RobotUtils = require("lib/robot_utils")
local Sender     = require("lib/sender")
local Commands   = require("src/commands")
local Navlib     = require("lib/navlib")
local JsonEncode = require("lib/jsonEncode")
local computer   = require("computer")

local Loop = {}
local conf

function Loop.init(config)
    conf = config
end

local function dispatch(parts)
    local command = parts[1]

    if command == "wait-a-bit"
        then os.sleep(10)

    elseif command == "move" then
        Commands.move(parts[2])

    elseif command == "update_inventory" then
        Sender.inventoryData()

    elseif command == "scanandbreak" then
        Commands.scanAndBreak(
            parts[2],
            tonumber(parts[3]),
            tonumber(parts[4]),
            tonumber(parts[5])
        )

    elseif command == "breakdown" then
        Commands.breakdown()
        Sender.touchingBlocks()

    elseif command == "getblocks" then
        Sender.touchingBlocks()
    elseif command == "scan" then
        Sender.blocksRadius(5)
    elseif command == "mediumScan" then
        Sender.blocksRadius(8)
    elseif command == "bigScan" then
        Sender.blocksRadius(32)

    elseif command == "factoryReset" then
        conf:set("id",         false)
        conf:set("configured", false)
        conf:save()

    elseif command == "getItem" then
        Commands.getItem(parts[2], parts[3], parts[4])
    elseif command == "ceckItem" then
        Commands.checkItem(parts[2], parts[3])

    elseif command == "equip" then
        Commands.equip()
    elseif command == "placedown" then
        Commands.placeDown(parts)
    elseif command == "place" then
        Commands.placeInFront(parts)
    elseif command == "placeup" then
        Commands.placeUp(parts)
    elseif command == "gtfilter" then
        Commands.gtFilter(parts)

    elseif command == "gtstock" then
        Commands.gtStock(parts)

    elseif command == "gtcircuit" then
        Commands.gtCircuit(parts)

    elseif command == "use" then
        Commands.use(parts)

    elseif command == "filters" then
        Commands.filters(parts)
    elseif command == "setfilter" then
        Commands.setFilter(parts)

    elseif command == "p2pread" then
        Commands.p2pRead()
    elseif command == "p2pfreq" then
        Commands.p2pFrequency(parts)
    elseif command == "p2pset" then
        Commands.p2pSet(parts)

    else
        print("Unknown command: " .. tostring(command))
    end
end

function Loop.tick()
    -- batteria e posizione viaggiano insieme alla richiesta del comando
    local payload = JsonEncode.encode({
        battery = computer.energy(),
        pos     = Navlib.getPosition(),
    })
    local raw = HttpClient.post(conf:get("ip") .. "/coda/robot/" .. conf:get("id"), payload)

    if type(raw) ~= "string" then
        return
    end

    raw = raw:gsub("%s+", "")

    if raw == "" then
        os.sleep(5)
        return
    end

    print(raw)
    dispatch(RobotUtils.split(raw, ","))
end

return Loop
