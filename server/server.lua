---@diagnostic disable: undefined-global, undefined-field, trailing-space

term.clear()
term.setCursorPos(1, 1)

---------------------------------------------------
--                     Setup                     --
---------------------------------------------------

local function findActualModem()
    return peripheral.find("modem", function(_, modem)
        return modem.isWireless() -- Check this modem is wireless.
    end)
end

local stock = peripheral.find("Create_StockTicker")
local pocket = peripheral.find("Create_Packager")
local inventory = peripheral.find("inventoryManager")

local modem = findActualModem()
local modemName = peripheral.getName(modem)
rednet.open(modemName)

local settingsFile = fs.open("./settings.json", "r")
local settings = textutils.unserialiseJSON(settingsFile.readAll())
settingsFile.close()
settings = {
    storageAddress = settings.storageAddress or "Storage",
    inventoryAddress = settings.inventoryAddress or "Pocket"
}

---------------------------------------------------
--               Helper functions                --
---------------------------------------------------

--- Prints out a message with a timestamp
--- @param message string The message to print
--- @param sender string Who is sending the message (for debugging)
--- @param fristTime boolean?
local function log(message, sender, fristTime)
    if not fristTime then
        print("\n")
    end
    term.setTextColor(colors.gray)
    print(sender.." ("..textutils.formatTime(os.time()).." Day "..os.day()..")")
    term.setTextColor(colors.white)
    write(message)
end

---------------------------------------------------
--                Handle requests                --
---------------------------------------------------

local function ping(sender, id)
    rednet.send(
        id,
        {
            sender = "Server",
            command = "success",
            arguments = {
                successful = "ping"
            }
        },
        "HiveStorage"
    )
    log("Got pinged", sender)
end

local function getStock(sender, id)
    rednet.send(
        id,
        {
            sender = "Server",
            command = "success",
            arguments = {
                successful = "getStock",
                returnValue = stock.stock(true)
            }
        },
        "HiveStorage"
    )
    log("Checked storage", sender)
end

local promises = {}

local function emptyPocket(sender)
    promises[#promises + 1] = {
        command = "emptyPocket",
        sender = sender
    }
end

local function runEmptyPocket(sender)
    if inventory then
        for i = 9, 35 do
            inventory.removeItemFromPlayer("Up", {fromSlot = i})
        end
    end
    
    pocket.setAddress(settings.storageAddress)
    repeat
        pocket.makePackage()
    until next(pocket.list()) == nil
    log("Emptied your inventory", sender)
end

local function pocketRequest(sender, item, amount, address, followUp)
    promises[#promises + 1] = {
        command = "pocketRequest",
        sender = sender,
        item = item,
        amount = amount or item.maxCount,
        address = address or settings.storageAddress,
        followUp = followUp
    }
end

local function runPocketRequest(sender, item, amount, address)
    local storedCount = 0
    for _, storedItem in pairs(stock.stock(true)) do
        if storedItem.name == item then
            storedCount = storedItem.count
        end
    end
    if storedCount >= amount then
        local count = stock.requestFiltered(address, {
            _requestCount = amount,
            name = item
        })
        log("Sent "..count.." copies of "..item.." to "..address, sender)
        return true
    end
    return false
end

local function fillPocket(sender, item, amount)
    promises[#promises + 1] = {
        command = "fillPocket",
        sender = sender,
        item = item,
        amount = amount or item.maxCount
    }
end

local function runFillPocket(sender, item, amount)
    for _, pocketItem in ipairs(pocket.list()) do
        if pocketItem.name == item.name then
            if pocketItem.count >= amount then
                    inventory.addItemToPlayer("Up", {name = item.name, count = amount})
                return true
            end
            return false
        end
    end
    return false
end

local function processPromises()
    while true do
        completedPromises = {}
        followUps = {}
        for index, request in ipairs(promises) do
            if request.command == "emptyPocket" then
                runEmptyPocket(request.sender)
                table.insert(completedPromises, index)
            elseif request.command == "fillPocket" then
                local successful =runFillPocket(request.sender, request.item, request.amount)
                if successful then
                    table.insert(completedPromises, index)
                end
            elseif request.command == "pocketRequest" then
                local successful = runPocketRequest(request.sender, request.item, request.amount)
                if successful then
                    table.insert(completedPromises, index)
                    if request.followUp then
                        table.insert(followUps, request.followUp)
                    end
                end
            else
                error("This line should be unreachable. How did you do that?")
            end
        end
        for _, index in ipairs(completedPromises) do
            table.remove(promises, index)
        end
        for _, followUp in ipairs(followUps) do
            followUp()
        end
        sleep(0.1)
    end
end

---------------------------------------------------
--       The stuff that will actually run        --
---------------------------------------------------

local function listenForRequests()
    while true do
        local id, message = rednet.receive("HiveStorage")
        message.sender = message["sender"] or ("computer ID "..textutils.serialize(id))
        if message.command == "ping" then
            ping(message.sender, id)
        elseif message.command == "getStock" then
            getStock(message.sender, id)
        elseif message.command == "emptyPocket" then
            emptyPocket(message.sender)
        elseif message.command == "pocketRequest" then
            pocketRequest(message.sender, message.arguments.item, message.arguments.amount, message.arguments.address)
        else
            log("Got something weird:\n"..textutils.serialize(message), "Computer ID "..id)
        end
    end
end

log("Started running", "Server", true)
 -- I'm not super sure what a `xpcall` is but Copilot said to use it so that the modem will actually close when the program breaks. -- It looks a lot like a try catch?
local ok, errorMessage = xpcall(
    function()
        parallel.waitForAll(listenForRequests, processPromises)
    end,
    debug.traceback
)

rednet.close(modemName)

if not ok then
    term.clear()
    term.setCursorPos(1,1)
    
    term.setTextColor(colors.gray)
    print("Something went wrong! :(")
    term.setTextColor(colors.white)
    print(errorMessage)
end
