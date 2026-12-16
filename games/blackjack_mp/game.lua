local lb = require('leaderboard_client')
assert(type(lb.limitAdvance)=='function' and type(lb.limitStatus)=='function' and type(lb.exitGuard)=='function', 'Leaderboard-Client veraltet: /leaderboard_client.lua aktualisieren')
local lbNames = {}
local args = {...}
local originalPullEvent = os.pullEvent
local guard
local function game(...)
--Blackjack Multiplayer--

local vers = "1.0"

--Made by Mavric--
--How to setup is on my youtube channel--
--Code on https://github.com/MavricMC/CC-BlackjackMP/--

--X cords for dealer cards on main screen depending on number of cards
local cords = {
    {23},
    {18, 26},
    {14, 22, 30},
    {10, 18, 26, 34},
    {6, 14, 22, 30, 38},
    {3, 11, 19, 27, 35, 43}
}

--X cords for each stack of player cords on main screen
local pCords = {
    {22},
    {14, 30},
    {7, 22, 38},
    {4, 16, 28, 40},
    {2, 12, 23, 33, 43}
}

--Y cords for stacking cards on main screen. Should change to gap multiplier
local yCords = {16, 18, 20, 22, 24, 26, 28}

--X cords for cards on mirros clients depending on number of cards
local mCords = {
    {23},
    {18, 26},
    {14, 22, 30},
    {10, 18, 26, 34},
    {6, 14, 22, 30, 38},
    {3, 11, 19, 27, 35, 43}
}

--Settings--
local atm = "casino_1"
local bankSide = "left"
local monSide = "right"
local modemSide = "bottom"
local server = 6829
local mainC = 5 --channel for sending stuff to the server--
local maxBet = 10000
local maxGames = 30
local cooldownMillis = 15 * 60 * 1000
local limitsPath = "/blackjackMP/multiplayer_limits.dat"
-- Entries at the same index belong to the same player station, from left to right.
local players = {10, 40, 20, 30}
local driveConfigPath = "/blackjackMP/drives.cfg"
if not fs.exists(driveConfigPath) then
    error("Drive setup missing. Run setup-four-players first.", 0)
end
local driveFile = fs.open(driveConfigPath, "r")
if not driveFile then error("Cannot read drive setup.", 0) end
local driveData = driveFile.readAll()
driveFile.close()
local validConfig, drives = pcall(textutils.unserialize, driveData)
if not validConfig or type(drives) ~= "table" or #drives ~= #players then
    error("Invalid drive setup. Run setup-four-players again.", 0)
end
local seenDrives = {}
for index = 1, #players do
    if type(drives[index]) ~= "string" or seenDrives[drives[index]] then
        error("Invalid drive setup. Run setup-four-players again.", 0)
    end
    seenDrives[drives[index]] = true
end
local betting = {{}}
local text = {{}}
local allInConfirmed = {}
local cooldownDisplays = {}
local roundInProgress = false
local activeFinalCards = {}

-- Store each floppy ID and its round count on the main computer.
local limits = {}
if fs.exists(limitsPath) then
    local file = fs.open(limitsPath, "r")
    if not file then error("Cannot read multiplayer cooldown data", 0) end
    local contents = file.readAll()
    file.close()
    local ok, saved = pcall(textutils.unserialize, contents)
    if not ok or type(saved) ~= "table" then
        error("Invalid multiplayer cooldown data: " .. limitsPath, 0)
    end
    limits = saved
end

local function saveLimits()
    local file = fs.open(limitsPath, "w")
    if not file then error("Cannot save multiplayer cooldown data", 0) end
    file.write(textutils.serialize(limits))
    file.close()
end

local function registerFloppy(account)
    local key = tostring(account)
    if not limits[key] then
        limits[key] = {rounds = 0, totalRounds = 0}
        saveLimits()
    end
end

local function cooldownRemaining(account)
    local entry = limits[tostring(account)]
    if not entry then return 0 end
    if (entry.rounds or 0)>0 and not entry.untilTime then entry.untilTime=os.epoch('utc')+3600000; saveLimits() end
    if not entry.untilTime then return 0 end
    local count,deadline,seconds=lb.limitStatus(entry.rounds,entry.untilTime,maxGames,os.epoch('utc'))
    if seconds>0 then return seconds end
    if count>0 then return 0 end
    -- Keep the final hand reserved until it is settled; after a restart the
    -- stored deadline still prevents bypassing the cooldown.
    if activeFinalCards[tostring(account)] then return 1 end
    entry.totalRounds = entry.totalRounds or entry.rounds or 0
    entry.rounds = 0
    entry.untilTime = nil
    saveLimits()
    return 0
end

local function reserveRound(account)
    local key = tostring(account)
    cooldownRemaining(account)
    local old = limits[key]
    local previous = old and {rounds = old.rounds, totalRounds = old.totalRounds, untilTime = old.untilTime} or nil
    local rounds = (old and old.rounds or 0) + 1
    local totalRounds = (old and (old.totalRounds or old.rounds) or 0) + 1
    limits[key] = {rounds = rounds, totalRounds = totalRounds, untilTime=old and old.untilTime or os.epoch('utc')+3600000}
    if rounds >= maxGames then
        limits[key].untilTime = os.epoch("utc") + cooldownMillis
        activeFinalCards[key] = true
    end
    saveLimits()
    return previous
end

local function undoReservedRound(account, previous)
    limits[tostring(account)] = previous
    activeFinalCards[tostring(account)] = nil
    saveLimits()
end

local function finishRound(account)
    local entry = limits[tostring(account)]
    if entry and entry.rounds >= maxGames then
        entry.untilTime = os.epoch("utc") + cooldownMillis
        activeFinalCards[tostring(account)] = nil
        saveLimits()
    end
end

--Game Buttons--
local buttons = {
--text, xpcall(
    {"Stand", 18, colors.black,},
    {"Hit", 24, colors.gray},
    {"Double", 28, colors.red}
}
--Without double--
local button = {
    {"Stand", 20, colors.black, 18, 24},
    {"Hit", 26, colors.gray, 24, 28}
}

--Functions--
local function playAllInWin()
    local speaker = peripheral.find("speaker")
    if not speaker then return end

    -- A rising fanfare followed by a short jackpot flourish.
    local notes = {12, 16, 19, 24, 19, 24, 21, 24, 19, 24}
    for _, pitch in ipairs(notes) do
        local ok = pcall(speaker.playNote, "pling", 1, pitch)
        if not ok then return end
        sleep(0.12)
    end
end

function balance(account, ATM, pin)
    local msg = {"bal", account, ATM, pin}
    rednet.send(server, msg, "banking")
    local send, mes, pro = rednet.receive("banking")
    if mes[1] == "balR" then
        return mes[2], mes[3]
    end
    return false, "oof"
end

function deposit(account, amount, ATM, pin)
    local msg = {"dep", account, amount, ATM, pin}
    rednet.send(server, msg, "banking")
    local send, mes, pro = rednet.receive("banking")
    if mes[1] == "depR" then
        return mes[2], mes[3]
    end
    return false, "oof"
end

-- A refund is not retried automatically if the bank response is missing.
local function refundBet(account, amount, ATM, pin)
    rednet.send(server, {"dep", account, amount, ATM, pin}, "banking")
    local sender, message = rednet.receive("banking", 5)
    if sender == server and type(message) == "table" and message[1] == "depR" then
        return message[2], message[3], true
    end
    return false, "Bank response unknown", false
end

function withdraw(account, amount, ATM, pin)
    local msg = {"wit", account, amount, ATM, pin}
    rednet.send(server, msg, "banking")
    local send, mes, pro = rednet.receive("banking")
    if send == server and type(mes) == "table" and mes[1] == "witR" then
        return mes[2], mes[3], true
    end
    return false, "Unexpected bank response", false
end

function transfer(account, account2, amount, ATM, pin)
    local msg = {"tra", account, account2, amount, ATM, pin}
    rednet.send(server, msg, "banking")
    local send, mes, pro = rednet.receive("banking")
    if mes[1] == "traR" then
        return mes[2], mes[3]
    end
    return false, "oof"
end

function clearRem(player)
    local msg = {"clear"}
    modem.transmit(player, mainC, msg)
end

function lineRem(y, player)
    local msg = {"line", y}
    modem.transmit(player, mainC, msg)
end

function backgroundRem(colour, player)
    local msg = {"background", colour}
    modem.transmit(player, mainC, msg)
end

function cursorRem(x, y, player)
    local msg = {"cursor", x, y}
    modem.transmit(player, mainC, msg)
end

function textRem(colour, player)
    local msg = {"text", colour}
    modem.transmit(player, mainC, msg)
end

function writeRem(text, player)
    local msg = {"write", text}
    modem.transmit(player, mainC, msg)
end

function soundRem(name, player)
    modem.transmit(player, mainC, {"sound", name})
end

function picRem(picName, x, y, player)
    local msg = {"pic", picName, x, y}
    modem.transmit(player, mainC, msg)
end

local function cardRank(value)
    if type(value) == "number" and value == math.floor(value) then
        return string.format("%.0f", value)
    end
    return tostring(value)
end

function drawCardRem(x, y, char, suit, Cplayer)
    local rank = cardRank(char)
    if (suit == "\5" or suit == "\6") then
        colour = colours.black
    else
        colour = colours.red
    end
    picRem("card", x, y, Cplayer)
    cursorRem(x + 1, y + 1, Cplayer)
    backgroundRem(1, Cplayer)
    textRem(colour, Cplayer)
    writeRem(rank, Cplayer)
    cursorRem(x + 3, y + 3, Cplayer)
    writeRem(suit, Cplayer)
    if rank == "10" then
        cursorRem(x + 4, y + 5, Cplayer)
    else
        cursorRem(x + 5, y + 5, Cplayer)
    end
    writeRem(rank, Cplayer)
end

function clearScreenRem(idle, insert, Splayer)
    backgroundRem(colours.green, Splayer)
    clearRem(Splayer)
    cursorRem(1, 1, Splayer)
    textRem(colours.black, Splayer)
    writeRem("Blackjack Mirror OS ", Splayer)
    cursorRem(1, 2, Splayer)
    textRem(colours.yellow, Splayer)
    writeRem("Made By Aziankevvv, Please Report Bugs", Splayer)
    if (idle) then
        picRem("logo", 20, 4, Splayer)
        if (insert) then
            backgroundRem(colours.green, Splayer)
            writeCenterRem("Please insert card", 13, Splayer)
        end
    end
end

function drawBetRem(PIN, number, Bplayer)
    local account = PIN and number or nil
    if not PIN then
        for index, player in ipairs(players) do
            if player == Bplayer then
                account = betting[index][4]
                break
            end
        end
    end
    local entry = account and limits[tostring(account)] or nil
    local totalPlayed = entry and (entry.totalRounds or entry.rounds) or 0
    clearScreenRem(false, false, Bplayer)
    picRem("logo", 20, 4, Bplayer)
    backgroundRem(colours.green, Bplayer)
    textRem(colours.lime, Bplayer)
    cursorRem(1, 3, Bplayer)
    if (PIN) then
        writeRem("ID:", Bplayer)
    else
        writeRem("$", Bplayer)
    end
    writeRem(number, Bplayer)
    cursorRem(20, 13, Bplayer)
    textRem(1, Bplayer)
    if (PIN) then
        writeRem("PIN:", Bplayer)
        local roundsLeft = math.max(0, maxGames - (entry and entry.rounds or 0))
        backgroundRem(colours.green, Bplayer)
        textRem(colours.yellow, Bplayer)
        writeCenterRem("Total played: " .. totalPlayed, 14, Bplayer)
        writeCenterRem("Games left: " .. roundsLeft .. " / " .. maxGames, 15, Bplayer)
    else
        writeRem("BET:", Bplayer)
    end
    if not PIN then
        backgroundRem(colours.green, Bplayer)
        textRem(colours.black, Bplayer)
        writeCenterRem("Max bet: $10000", 14, Bplayer)
        writeCenterRem("Total played: " .. totalPlayed, 15, Bplayer)
    end
    drawX(Bplayer)
end

function writeCenterRem(text, y, player)
    cursorRem(math.floor(26 - (string.len(text) / 2)), y, player)
    writeRem(text, player)
end

local function refreshPartialLimits()
    if roundInProgress then return end
    for index,seat in ipairs(betting or {}) do
        local account=seat[4]
        local entry=account and limits[tostring(account)]
        if seat[3] and not seat[1] and not seat[2] and entry and
            (entry.rounds or 0)>0 and entry.rounds<maxGames and
            entry.untilTime and entry.untilTime<=os.epoch("utc") then
            cooldownRemaining(account)
            backgroundRem(colours.green,players[index])
            textRem(colours.yellow,players[index])
            cursorRem(1,15,players[index])
            lineRem(15,players[index])
            writeCenterRem("Games left: "..maxGames.." / "..maxGames,15,players[index])
        end
    end
end
local function updateCooldownDisplays()
    for index, display in pairs(cooldownDisplays) do
        local seconds = cooldownRemaining(display.account)
        if seconds <= 0 then
            cooldownDisplays[index] = nil
            if roundInProgress then
                clearScreenRem(true, false, players[index])
                writeCenterRem("Round in progress", 13, players[index])
                writeCenterRem("Please wait for the next round", 14, players[index])
            else
                clearScreenRem(true, true, players[index])
            end
        elseif seconds ~= display.shown then
            if not display.shown then
                clearScreenRem(true, false, players[index])
                backgroundRem(colours.green, players[index])
                textRem(colours.yellow, players[index])
                writeCenterRem("Cooldown active", 12, players[index])
            end
            backgroundRem(colours.green, players[index])
            textRem(colours.white, players[index])
            cursorRem(1, 14, players[index])
            lineRem(14, players[index])
            writeCenterRem(string.format("Time left: %02d:%02d", math.floor(seconds / 60), seconds % 60), 14, players[index])
            display.shown = seconds
        end
    end
end

function checkX(x, y)
    if x == 49 and y == 17 then
        return true
    else
        return false
    end
end

function drawX(Xplayer)
    textRem(colors.white, Xplayer)
    backgroundRem(colours.red, Xplayer)
    cursorRem(49, 17, Xplayer)
    writeRem("X", Xplayer)
end

local function drawCancel(player)
    backgroundRem(colours.red, player)
    textRem(colours.white, player)
    cursorRem(3, 17, player)
    writeRem(" CANCEL ", player)
end

function clearScreen(insert)
    term.setBackgroundColour(colours.green)
    term.clear()
    term.setCursorPos(1, 1)
    term.setTextColour(colours.black)
    term.write("BlackjackMP OS ")
    term.write(vers)
    term.setCursorPos(1, 2)
    term.setTextColour(colours.yellow)
    term.write("Made By Aziankevvv, Please Report Bugs")
    if (insert) then
        local pic = paintutils.loadImage("/blackjackMP/logo.nfp")
        local width, height = term.getSize()
        local logoX = math.max(1, math.floor((width - 12) / 2) + 1)
        local logoY = math.max(4, math.floor((height - 7) / 2) - 2)
        paintutils.drawImage(pic, logoX, logoY)
        term.setBackgroundColour(colours.green)
        writeCenter("Please insert card", math.min(height, logoY + 9))
    end
end

function drawCard(x, y, char, suit)
    local rank = cardRank(char)
    if (suit == "\5" or suit == "\6") then
        colour = colours.black
    else
        colour = colours.red
    end
    local pic = paintutils.loadImage("/blackjackMP/card.nfp")
    paintutils.drawImage(pic, x, y)
    term.setCursorPos(x + 1, y + 1)
    term.setBackgroundColour(1)
    term.setTextColor(colour)
    term.write(rank)
    term.setCursorPos(x + 3, y + 3)
    term.write(suit)
    if rank == "10" then
        term.setCursorPos(x + 4, y + 5)
    else
        term.setCursorPos(x + 5, y + 5)
    end
    term.write(rank)
end

function drawBack(x, y)
    local pic = paintutils.loadImage("/blackjackMP/cardBack.nfp")
    paintutils.drawImage(pic, x, y)
end

function drawButtons(double, bPlayer)
    textRem(colors.white, bPlayer)
    if (double) then
        for k, v in pairs(buttons) do
            backgroundRem(v[3], bPlayer)
            cursorRem(v[2], 18, bPlayer)
            writeRem(v[1], bPlayer)
        end
    else
        for k, v in pairs(button) do
            backgroundRem(v[3], bPlayer)
            cursorRem(v[2], 18, bPlayer)
            writeRem(v[1], bPlayer)
        end
    end
end

local function cardX(positions, count, index)
    if positions[count] then return positions[count][index] end
    -- Spread additional cards across the 51-column display without exceeding it.
    local step = count > 1 and math.max(1, math.min(8, math.floor(44 / (count - 1)))) or 0
    return math.max(1, math.floor((51 - ((count - 1) * step + 7)) / 2) + 1) + (index - 1) * step
end

local function mainPlayerY()
    local _, height = term.getSize()
    return math.max(4, math.min(math.max(13, math.floor(height * 0.52)), height - 13))
end

local function mainPlayerX(index)
    local width = term.getSize()
    local slot = width / #players
    return math.max(1, math.min(width - 6, math.floor((index - 0.5) * slot - 3)))
end

local function mainSeatBounds(index)
    local width = term.getSize()
    return math.floor((index - 1) * width / #players) + 1,
        math.floor(index * width / #players)
end

local function drawMainHand(seat, hand, y)
    local count = #hand
    if count == 0 then return end

    local left, right = mainSeatBounds(seat)
    local available = right - left + 1
    -- Keep a visible gap between neighbouring players whenever space permits.
    if count >= 4 and available >= count * 2 + 2 then
        left = left + 1
        right = right - 1
        available = right - left + 1
    end
    local step = count > 1 and math.min(8, math.floor((available - 7) / (count - 1))) or 0

    if count >= 4 or (count > 1 and step < 3) then
        -- Four or more cards use compact faces inside this player's slot.
        local faceWidth = math.max(2, math.min(3, math.floor(available / count)))
        local start = left + math.max(0, math.floor((available - count * faceWidth) / 2))
        for index, card in ipairs(hand) do
            local x = start + (index - 1) * faceWidth
            local blackSuit = card[3] == "\5" or card[3] == "\6"
            local faceColor = index % 2 == 0 and colors.lightGray or colors.white
            term.setBackgroundColor(faceColor)
            term.setTextColor(blackSuit and colors.black or colors.red)
            for row = 0, 3 do
                term.setCursorPos(x, y + row)
                term.write(string.rep(" ", faceWidth))
            end
            if faceWidth >= 3 then
                term.setBackgroundColor(colors.black)
                for row = 0, 3 do
                    term.setCursorPos(x + faceWidth - 1, y + row)
                    term.write(" ")
                end
                term.setBackgroundColor(faceColor)
            end
            term.setCursorPos(x, y)
            term.write(cardRank(card[2]))
            term.setCursorPos(x, y + 2)
            term.write(card[3])
        end
        term.setBackgroundColor(colors.green)
        term.setTextColor(colors.white)
        return
    end

    local width = (count - 1) * step + 7
    local start = left + math.max(0, math.floor((available - width) / 2))
    for index, card in ipairs(hand) do
        drawCard(start + (index - 1) * step, y, card[2], card[3])
    end
end

local function mainDealerX(count, index)
    local width = term.getSize()
    local step = count > 1 and math.max(1, math.min(8, math.floor((width - 7) / (count - 1)))) or 0
    local start = math.max(1, math.floor((width - ((count - 1) * step + 7)) / 2) + 1)
    return start + (index - 1) * step
end

function drawScreen(sNum, dub, play, blank)
    clearScreen(false)
    if (blank) then
        drawCard(mainDealerX(2, 1), 4, cards.dealer[1][2], cards.dealer[1][3])
        drawBack(mainDealerX(2, 2), 4)
    else
        for k, v in pairs(cards.dealer) do
            drawCard(mainDealerX(table.maxn(cards.dealer), k), 4, v[2], v[3])
        end
    end
    local playerY = mainPlayerY()
    for seat, hand in ipairs(cards.player) do
        drawMainHand(seat, hand, playerY)
    end
    if (play) then
        clearScreenRem(false, false, players[sNum])
        drawButtons(dub, players[sNum])
        for k, v in pairs(cards.player[sNum]) do
            drawCardRem(cardX(mCords, table.maxn(cards.player[sNum]), k), 10, v[2], v[3], players[sNum])
        end
    end
end

function writeCenter(text, y)
    local width = term.getSize()
    term.setCursorPos(math.max(1, math.floor((width - string.len(text)) / 2) + 1), y)
    term.write(text)
end

local countdownDigits = {
    ["0"] = {"111", "101", "101", "101", "111"},
    ["1"] = {"010", "110", "010", "010", "111"},
    ["2"] = {"111", "001", "111", "100", "111"},
    ["3"] = {"111", "001", "111", "001", "111"},
    ["4"] = {"101", "101", "111", "001", "001"},
    ["5"] = {"111", "100", "111", "001", "111"},
    ["6"] = {"111", "100", "111", "101", "111"},
    ["7"] = {"111", "001", "010", "010", "010"},
    ["8"] = {"111", "101", "111", "101", "111"},
    ["9"] = {"111", "101", "111", "001", "111"}
}

local function drawMainCountdown(seconds)
    local width, height = term.getSize()
    local value = tostring(seconds)
    local scaleX = math.max(1, math.min(5, math.floor(width / (#value * 4 - 1))))
    local scaleY = math.max(1, math.min(3, math.floor((height - 5) / 5)))
    local digitWidth = (#value * 4 - 1) * scaleX
    local xStart = math.max(1, math.floor((width - digitWidth) / 2) + 1)
    local yStart = math.max(3, math.floor((height - 5 * scaleY) / 2) + 1)

    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
    term.clear()
    local title = "ROUND STARTS IN"
    term.setCursorPos(math.max(1, math.floor((width - #title) / 2) + 1), 2)
    term.write(title)

    term.setBackgroundColor(colors.yellow)
    for digitIndex = 1, #value do
        local digit = countdownDigits[value:sub(digitIndex, digitIndex)]
        for row = 1, 5 do
            for column = 1, 3 do
                if digit[row]:sub(column, column) == "1" then
                    for dy = 0, scaleY - 1 do
                        term.setCursorPos(xStart + ((digitIndex - 1) * 4 + column - 1) * scaleX,
                            yStart + (row - 1) * scaleY + dy)
                        term.write(string.rep(" ", scaleX))
                    end
                end
            end
        end
    end
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
end

function getDrive(drive)
    for k, v in pairs(drives) do
        if v == drive then
            return true, k
        end
    end
    return false
end

function getPlayer(channel)
    for k, v in pairs(players) do
        if v == channel then
            return true, k
        end
    end
    return false
end

function pinpad(eventType, value)
    -- Printable input is handled only through the char event.
    -- The accompanying key event describes the same physical keypress,
    -- so accepting digits from both events would enter a digit twice.
    if eventType == "char" then
        if value == "." then
            return true, 10 -- Backspace behaviour retained from the original.
        end

        local number = tonumber(value)
        if number and number >= 0 and number <= 9 then
            return true, number
        end

    elseif eventType == "key" then
        -- Use the keys API instead of hard-coded key-code numbers.
        if value == keys.backspace then
            return true, 10
        elseif value == keys.enter or value == keys.numPadEnter then
            return true, 11
        end
    end

    return false
end

--{"Stand", 20, colors.black, 18, 24},
function buttonClick(x, y, cDub)
    if (cDub) then
        for k, v in pairs(buttons) do
            if x >= v[2] and x < (v[2] + string.len(v[1])) and y == 18 then
                return true, k
            end
        end
    else
        for k, v in pairs(button) do
            if x >= v[2] and x < (v[2] + string.len(v[1])) and y == 18 then
                return true, k
            end
        end
    end
    return false
end

--Check if a hand has a ace--
function isAce(Adeck)
    --Loops through all the cards and returns true if it finds an ace--
    for k, v in pairs(Adeck) do
        if (Adeck[k][2] == "A") then
            return true
        end
    end
    --Returns false if it find nothing--
    return false
end

function getTotal(deck)
    local deckTotal = 0
    for k, v in pairs(deck) do
        deckTotal = deckTotal + v[1]
    end

    if (isAce(deck)) then
        --If there is an ace and the total is less than 12 than offset score by 10--
        if (deckTotal > 11) then
            return deckTotal
        else
            return deckTotal + 10
        end
    else
        return deckTotal
    end
end

function allStand()
    local total = {}
    for p, t in pairs(cards.player) do
        total[p] = getTotal(t)
    end

    local ress = {}

    for k, v in pairs(cards.player) do
        if total[k] > 21 then
            ress[k] = 10
        else
            ress[k] = 11
        end
    end

    local dTotal = getTotal(cards.dealer)
    while dTotal < 16 do
        num = math.random(1, table.maxn(cards.deck))
        card = cards.deck[num]
        table.remove(cards.deck, num)
        table.insert(cards.dealer, card)
        dTotal = getTotal(cards.dealer)
        drawScreen(0, false, false, false)
        if dTotal > 21 then
            return true, ress
        end
    end

    for k, v in pairs(cards.player) do
        if ress[k] == 11 then
            if total[k] > dTotal then
                ress[k] = 1
            elseif total[k] < dTotal then
                ress[k] = 2
            elseif total[k] == dTotal then
                ress[k] = 3
            else
                ress[k] = 0
            end
        end
    end
    return dee, ress
end

--Mirror game function--
function mirrorGame(gPlayer, playerNum)
    clearScreenRem(false, false, gPlayer)
    local Du = false
    if betting[playerNum][5] >= (tonumber(text[playerNum][1]) * 2)
        and tonumber(text[playerNum][1]) * 2 <= maxBet then
        Du = true
    end
    num = math.random(1, table.maxn(cards.deck))
    card = cards.deck[num]
    table.remove(cards.deck, num)
    table.insert(cards.player[playerNum], card)

    num = math.random(1, table.maxn(cards.deck))
    card = cards.deck[num]
    table.remove(cards.deck, num)
    table.insert(cards.player[playerNum], card)
    drawScreen(playerNum, Du, true, true)

    local loop = true
    while loop do
        local data = {os.pullEvent()}
        if data[1] == "disk" then
            local isDrive, index = getDrive(data[2])
            if isDrive then
                local account = disk.getID(data[2])
                disk.eject(data[2])
                if account and not betting[index][2] and cooldownRemaining(account) > 0 then
                    cooldownDisplays[index] = {account = account}
                end
            end
        elseif data[1] == "modem_message" then
            if data[4] == players[playerNum] then
                isP, pNum = getPlayer(data[4])
                if (isP) then
                    if data[5][1] == "mouse_click" then
                        local click, butt = buttonClick(data[5][3], data[5][4], Du)
                        if butt == 1 then
                            backgroundRem(colours.green, gPlayer)
                            textRem(colours.black, gPlayer)
                            writeCenterRem("Stand", 6, gPlayer)
                            return
                        elseif butt == 2 then
                            Du = false
                            if table.maxn(cards.player[playerNum]) < 7 then
                                num = math.random(1, table.maxn(cards.deck))
                                card = cards.deck[num]
                                table.remove(cards.deck, num)
                                table.insert(cards.player[playerNum], card)
                                drawScreen(playerNum, Du, true, true)

                                local total = getTotal(cards.player[playerNum])
                                if total > 21 then
                                    --Player bust--
                                    backgroundRem(colours.green, gPlayer)
                                    textRem(colours.black, gPlayer)
                                    writeCenterRem("Bust", 6, gPlayer)
                                    return
                                end

                                if table.maxn(cards.player[playerNum]) > 6 then
                                    --Seven cards: end the turn and wait for the dealer.
                                    backgroundRem(colours.green, gPlayer)
                                    textRem(colours.black, gPlayer)
                                    writeCenterRem("Stand", 6, gPlayer)
                                    return
                                end
                            end
                        elseif butt == 3 then
                            if (Du) and table.maxn(cards.player[playerNum]) == 2 then
                                local suc, res = withdraw(betting[playerNum][4], tonumber(text[playerNum][1]), atm, text[playerNum][2])
                                if (suc) then
                                    text[playerNum][1] = tostring(tonumber(text[playerNum][1]) * 2)

                                    num = math.random(1, table.maxn(cards.deck))
                                    card = cards.deck[num]
                                    table.remove(cards.deck, num)
                                    table.insert(cards.player[playerNum], card)

                                    drawScreen(playerNum, Du, true, true)
                                    backgroundRem(colours.green, gPlayer)
                                    textRem(colours.black, gPlayer)
                                    writeCenterRem("Double", 6, gPlayer)
                                    return
                                else
                                    writeCenterRem("Error: ".. res, 6, players[pNum])
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

--setup--
modem = peripheral.wrap(modemSide)
modem.open(mainC)
rednet.open(bankSide)

m = peripheral.wrap(monSide)
m.setTextScale(1)
local monitorWidth, monitorHeight = m.getSize()
-- Leave room for two full cards per station on a four-player table.
if monitorWidth < 56 or monitorHeight < 26 then m.setTextScale(0.5) end
term.redirect(m)

guard=lb.exitGuard(function()
    if roundInProgress then return false end
    for _,seat in pairs(betting or {}) do if seat[2] then return false end end
    return true
end)
local function runGame()
while true do
    roundInProgress = false
    allInConfirmed = {}
    -- Return cards inserted while the previous round was settling.
    for index, drive in ipairs(drives) do
        if peripheral.getType(drive) == "drive" and disk.isPresent(drive) then
            local account = disk.getID(drive)
            disk.eject(drive)
            if account and cooldownRemaining(account) > 0 then
                cooldownDisplays[index] = {account = account}
            end
        end
    end
    --Betting setup--
    betting = {}
    text = {}
    for index = 1, #players do
        betting[index] = {false, false, false, 0, 0} --betting, confirmed, card present, ID, balance
        text[index] = {"", ""} --bet amount, PIN
    end

    clearScreen(true)
    for index, player in ipairs(players) do
        if cooldownDisplays[index] then
            cooldownDisplays[index].shown = nil
        else
            clearScreenRem(true, true, player)
        end
    end

    --Betting loop--
    local loop = true
    local bettingDeadline = nil
    local countdownTimer = nil
    local lastCountdown = nil
    local roundSnapshots = {}
    local refundBlocked = false
    while loop do
        if bettingDeadline then
            local seconds = math.max(0, math.ceil((bettingDeadline - os.epoch("utc")) / 1000))
            if seconds ~= lastCountdown then
                drawMainCountdown(seconds)
                for _, player in pairs(players) do
                    backgroundRem(colours.green, player)
                    textRem(colours.yellow, player)
                    cursorRem(1, 16, player)
                    lineRem(16, player)
                    writeCenterRem("Game starts in " .. seconds .. "s", 16, player)
                end
                lastCountdown = seconds
            end
            if seconds == 0 then break end
            if countdownTimer then os.cancelTimer(countdownTimer) end
            countdownTimer = os.startTimer(math.max(0, math.min(1, (bettingDeadline - os.epoch("utc")) / 1000)))
        end
        local isP = false
        local pNum = 0
        local tNum = 0
        local data = {guard.pullEvent()}
        if data[1] == "casino_admin_exit" then return end
        if refundBlocked and data[1] == "disk" then
            local isDrive = getDrive(data[2])
            if isDrive then disk.eject(data[2]) end
        elseif data[1] == "disk" and not refundBlocked then
            isP, pNum = getDrive(data[2])
            if (isP) then
                local id = disk.getID(data[2])
                local nameOk,name=pcall(disk.getLabel,data[2]); if id and nameOk then lbNames[id]=name end
                disk.eject(data[2])
                if id ~= nil then
                    if betting[pNum][3] == false then
                        local alreadyInUse = false
                        for otherPlayer, otherBet in pairs(betting) do
                            if otherPlayer ~= pNum and otherBet[3] and otherBet[4] == id then
                                alreadyInUse = true
                                break
                            end
                        end
                        if alreadyInUse then
                            clearScreenRem(true, false, players[pNum])
                            writeCenterRem("Account already in use!", 12, players[pNum])
                            writeCenterRem("Insert a different card", 13, players[pNum])
                            cooldownDisplays[pNum] = nil
                        else
                            registerFloppy(id)
                            if cooldownRemaining(id) > 0 then
                                cooldownDisplays[pNum] = {account = id}
                            else
                                cooldownDisplays[pNum] = nil
                                drawBetRem(true, id, players[pNum])
                                betting[pNum][3] = true
                                betting[pNum][4] = id
                            end
                        end
                    end
                end
            end
        elseif data[1] == "modem_message" and not refundBlocked then
            isP, pNum = getPlayer(data[4])
            if (isP) then
                if data[5][1] == "mouse_click" then
                    if betting[pNum][2] and data[5][4] == 17 and data[5][3] >= 3 and data[5][3] <= 10 then
                        local account = betting[pNum][4]
                        local amount = tonumber(text[pNum][1])
                        local returned, reason, bankReplied = refundBet(account, amount, atm, text[pNum][2])
                        if returned then
                            undoReservedRound(account, roundSnapshots[pNum])
                            roundSnapshots[pNum] = nil
                            betting[pNum] = {false, false, false, 0, 0}
                            text[pNum] = {"", ""}
                            allInConfirmed[pNum] = nil
                            clearScreenRem(true, false, players[pNum])
                            writeCenterRem("Bet refunded: $" .. amount, 12, players[pNum])
                            writeCenterRem("Please insert card", 14, players[pNum])
                            local readyPlayers = 0
                            for _, entry in ipairs(betting) do
                                if entry[2] then readyPlayers = readyPlayers + 1 end
                            end
                            if readyPlayers < 2 then
                                bettingDeadline = nil
                                lastCountdown = nil
                                if countdownTimer then os.cancelTimer(countdownTimer) end
                                countdownTimer = nil
                                clearScreen(readyPlayers == 0)
                                if readyPlayers == 1 then writeCenter("Waiting for another player", 13) end
                                for index, entry in ipairs(betting) do
                                    if entry[2] then
                                        backgroundRem(colours.green, players[index])
                                        textRem(colours.yellow, players[index])
                                        cursorRem(1, 16, players[index])
                                        lineRem(16, players[index])
                                        writeCenterRem("Waiting for another player", 16, players[index])
                                    end
                                end
                            end
                        elseif bankReplied then
                            backgroundRem(colours.green, players[pNum])
                            textRem(colours.black, players[pNum])
                            writeCenterRem("Refund failed: " .. tostring(reason), 14, players[pNum])
                        else
                            -- The deposit may have succeeded. Freeze betting to avoid double refunds.
                            refundBlocked = true
                            bettingDeadline = nil
                            if countdownTimer then os.cancelTimer(countdownTimer) end
                            countdownTimer = nil
                            cooldownDisplays = {}
                            for _, player in ipairs(players) do
                                clearScreenRem(false, false, player)
                                writeCenterRem("Refund status unknown", 12, player)
                                writeCenterRem("Please contact staff", 14, player)
                            end
                            clearScreen(false)
                            writeCenter("Refund status unknown - contact staff", 13)
                        end
                    elseif (betting[pNum][3]) then
                        if (betting[pNum][2] == false) then
                            if (checkX(data[5][3], data[5][4])) then
                                betting[pNum][1] = false
                                betting[pNum][3] = false
                                betting[pNum][4] = 0
                                betting[pNum][5] = 0
                                text[pNum][1] = ""
                                text[pNum][2] = ""
                                clearScreenRem(true, true, players[pNum])
                            end
                        end
                    end
                elseif data[5][1] == "char" or data[5][1] == "key" then
                    if (betting[pNum][1]) then
                        if (betting[pNum][3]) then
                            if (betting[pNum][2] == false) then
                                local isKey, keyNum = pinpad(data[5][1], data[5][2])
                                if (isKey) then
                                    if keyNum == 10 then
                                        if string.len(text[pNum][1]) > 0 then
                                            text[pNum][1] = string.sub(text[pNum][1], 1, string.len(text[pNum][1]) -1)
                                            backgroundRem(colours.green, players[pNum])
                                            textRem(1, players[pNum])
                                            cursorRem(1, 13, players[pNum])
                                            lineRem(13, players[pNum])
                                            cursorRem(20, 13, players[pNum])
                                            writeRem("BET: ", players[pNum])
                                            writeRem(text[pNum][1], players[pNum])
                                        end
                                    elseif keyNum == 11 then
                                        if tonumber(text[pNum][1]) then
                                            if text[pNum][1] ~= "" then
                                                local amount = tonumber(text[pNum][1])
                                                if betting[pNum][5] >= amount and amount > 0 and amount <= maxBet then
                                                    local account = betting[pNum][4]
                                                    local previous = reserveRound(account)
                                                    local suc, res, bankReplied = withdraw(account, amount, atm, text[pNum][2])
                                                    clearScreenRem(false, false, players[pNum])
                                                    backgroundRem(colours.green, players[pNum])
                                                    if (suc) then
                                                        writeCenterRem("Your bet of $".. text[pNum][1].. " has been set", 13, players[pNum])
                                                        writeCenterRem("Cancel before the round starts", 14, players[pNum])
                                                        drawCancel(players[pNum])
                                                        betting[pNum][2] = true
                                                        roundSnapshots[pNum] = previous
                                                        allInConfirmed[pNum] = amount == betting[pNum][5]
                                                        local readyPlayers = 0
                                                        for _, entry in ipairs(betting) do
                                                            if entry[2] then readyPlayers = readyPlayers + 1 end
                                                        end
                                                        if readyPlayers < 2 then
                                                            textRem(colours.yellow, players[pNum])
                                                            writeCenterRem("Waiting for another player", 16, players[pNum])
                                                            clearScreen(false)
                                                            writeCenter("Waiting for another player", 13)
                                                        else
                                                            bettingDeadline = os.epoch("utc") + 10000
                                                            lastCountdown = nil
                                                        end
                                                    else
                                                        if bankReplied then
                                                            undoReservedRound(account, previous)
                                                        else
                                                            -- The request may have been processed; keep the round counted.
                                                            finishRound(account)
                                                            betting[pNum][1] = false
                                                            betting[pNum][3] = false
                                                            betting[pNum][4] = 0
                                                            text[pNum][1] = ""
                                                            text[pNum][2] = ""
                                                            writeCenterRem("Check balance; insert card again", 14, players[pNum])
                                                        end
                                                        writeCenterRem("Error: ".. res, 13, players[pNum])
                                                    end
                                                else
                                                    clearScreenRem(true, false, players[pNum])
                                                    backgroundRem(colours.green, players[pNum])
                                                    if amount > maxBet then
                                                        writeCenterRem("Max bet is $10000!", 13, players[pNum])
                                                    elseif amount <= 0 then
                                                        writeCenterRem("Must be more than zero!", 13, players[pNum])
                                                    else
                                                        writeCenterRem("Must be enough money in your account!", 13, players[pNum])
                                                    end
                                                    betting[pNum][1] = false
                                                    betting[pNum][3] = false
                                                    betting[pNum][4] = 0
                                                    betting[pNum][5] = 0
                                                    text[pNum][1] = ""
                                                    text[pNum][2] = ""
                                                    writeCenterRem("Please insert card again", 14, players[pNum])
                                                end
                                            end
                                        end
                                    elseif keyNum >= 0 and keyNum <= 9 then
                                        if string.len(text[pNum][1]) < 5 then
                                            text[pNum][1] = text[pNum][1].. keyNum
                                            backgroundRem(colours.green, players[pNum])
                                            textRem(1, players[pNum])
                                            cursorRem(24 + string.len(text[pNum][1]), 13, players[pNum])
                                            writeRem(keyNum, players[pNum])
                                        end
                                    end
                                end
                            end
                        end
                    else
                        if (betting[pNum][3]) then
                            if (betting[pNum][2] == false) then
                                local isKey, keyNum = pinpad(data[5][1], data[5][2])
                                if (isKey) then
                                    if keyNum == 10 then
                                        if string.len(text[pNum][2]) > 0 then
                                            text[pNum][2] = string.sub(text[pNum][2], 1, string.len(text[pNum][2]) -1)
                                            backgroundRem(colours.green, players[pNum])
                                            textRem(1, players[pNum])
                                            cursorRem(1, 13, players[pNum])
                                            lineRem(13, players[pNum])
                                            cursorRem(20, 13, players[pNum])
                                            writeRem("PIN: ", players[pNum])
                                            writeRem(string.sub("****", 1, string.len(text[pNum][2])), players[pNum])
                                        end
                                    elseif keyNum == 11 then
                                        if string.len(text[pNum][2]) == 5 then
                                            local suc, res = balance(betting[pNum][4], atm, text[pNum][2])
                                            if (suc) then
                                                betting[pNum][5] = tonumber(res)
                                                lb.balance(betting[pNum][4],lbNames[betting[pNum][4]],tonumber(res))
                                                betting[pNum][1] = true
                                                drawBetRem(false, res, players[pNum])
                                            else
                                                betting[pNum][3] = false
                                                betting[pNum][4] = 0
                                                text[pNum][2] = ""
                                                clearScreenRem(true, false, players[pNum])
                                                backgroundRem(colours.green, players[pNum])
                                                writeCenterRem(res, 13, players[pNum])
                                                writeCenterRem("Please insert card again", 14, players[pNum])
                                            end
                                        end
                                    elseif keyNum >= 0 and keyNum <= 9 then
                                        if string.len(text[pNum][2]) < 5 then
                                            text[pNum][2] = text[pNum][2].. keyNum
                                            backgroundRem(colours.green, players[pNum])
                                            textRem(1, players[pNum])
                                            cursorRem(24 + string.len(text[pNum][2]), 13, players[pNum])
                                            writeRem("*", players[pNum])
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    --Main setup--
    roundInProgress = true
    os.loadAPI("blackjackMP/cards.lua")
    -- Support older cards.lua files which contain only three player hands.
    for index = 1, #players do
        cards.player[index] = cards.player[index] or {}
    end
    clearScreen(false)

    --Get dealers cards--
    num = math.random(1, table.maxn(cards.deck))
    card = cards.deck[num]
    table.remove(cards.deck, num)
    table.insert(cards.dealer, card)

    num = math.random(1, table.maxn(cards.deck))
    card = cards.deck[num]
    table.remove(cards.deck, num)
    table.insert(cards.dealer, card)

    --Main loop--
    local roundPlayers = {}
    for index, player in pairs(players) do
        if betting[index][2] then
            roundPlayers[index] = player
        elseif not cooldownDisplays[index] then
            clearScreenRem(true, false, player)
            writeCenterRem("Round in progress", 13, player)
            writeCenterRem("Please wait for the next round", 14, player)
        end
    end
    for k, v in pairs(roundPlayers) do
        mirrorGame(v, k)
    end
    drawScreen(0, Du, false, false)
    local bust, Gres = allStand()
    if bust then
        for k, v in pairs(roundPlayers) do
            drawScreen(k, Du, true, false)
            backgroundRem(colours.green, v)
            textRem(colours.black, v)
            local cash = tonumber(text[k][1])
            if Gres[k] == 10 then
                writeCenterRem("Bust", 6, v)
                soundRem("bust", v)
                cash = 0
            elseif Gres[k] == 11 then
                textRem(colours.red, v)
                writeCenterRem("Win", 6, v)
                soundRem("win", v)
                if allInConfirmed[k] then playAllInWin() end
                cash = cash * 2
            else
                writeCenterRem("Error. Returning money", 6, v)
            end
            local leaderboardPaid = cash == 0
            if cash ~= 0 then
                local suc, res = deposit(betting[k][4], cash, atm, text[k][2])
                if suc then
                    leaderboardPaid = true
                    writeCenterRem("Deposited your winings of: ".. cash, 7, v)
                else
                    textRem(colours.black, v)
                    writeCenterRem("Error: ".. res, 7, v)
                end
            end
            if leaderboardPaid and (Gres[k]==10 or Gres[k]==11) then lb.record("Blackjack MP",betting[k][4],lbNames[betting[k][4]],tonumber(text[k][1]),cash,betting[k][5]-tonumber(text[k][1])+cash) end
        end

        term.setBackgroundColor(colours.green)
        term.setTextColor(colors.black)
        writeCenter("Dealer bust", mainPlayerY() - 2)
        for k, v in pairs(roundPlayers) do
            term.setTextColor(colors.black)
            term.setCursorPos(mainPlayerX(k), mainPlayerY() - 1)
            if Gres[k] == 10 then
                term.write(" Bust")
            elseif Gres[k] == 11 then
                term.setTextColor(colors.red)
                term.write("  Win")
            else
                term.write(" Error")
            end
        end
    else
        for k, v in pairs(roundPlayers) do
            drawScreen(k, Du, true, false)
            backgroundRem(colours.green, v)
            textRem(colours.black, v)
            local cash = tonumber(text[k][1])
            if Gres[k] == 0 then
                writeCenterRem("Error. Returning money", 6, v)
            elseif Gres[k] == 1 then
                textRem(colours.red, v)
                writeCenterRem("Win", 6, v)
                soundRem("win", v)
                if allInConfirmed[k] then playAllInWin() end
                cash = cash * 2
            elseif Gres[k] == 2 then
                writeCenterRem("Lose", 6, v)
                soundRem("lose", v)
                cash = 0
            elseif Gres[k] == 3 then
                textRem(colours.white, v)
                writeCenterRem("Push", 6, v)
                soundRem("push", v)
            elseif Gres[k] == 10 then
                writeCenterRem("Bust", 6, v)
                soundRem("bust", v)
                cash = 0
            else
                writeCenterRem("Error. Returning money", 6, v)
            end
            local leaderboardPaid = cash == 0
            if cash ~= 0 then
                local suc, res = deposit(betting[k][4], cash, atm, text[k][2])
                if (suc) then
                    leaderboardPaid = true
                    writeCenterRem("Deposited your winings of: ".. cash, 7, v)
                    soundRem("deposit", v)
                else
                    textRem(colours.black, v)
                    writeCenterRem("Error: ".. res, 7, v)
                end
            end
            if leaderboardPaid and (Gres[k]==1 or Gres[k]==2 or Gres[k]==3 or Gres[k]==10) then lb.record("Blackjack MP",betting[k][4],lbNames[betting[k][4]],tonumber(text[k][1]),cash,betting[k][5]-tonumber(text[k][1])+cash) end
        end

        term.setBackgroundColor(colours.green)
        for k, v in pairs(roundPlayers) do
            term.setTextColor(colors.black)
            term.setCursorPos(mainPlayerX(k), mainPlayerY() - 1)
            if Gres[k] == 0 then
                term.write(" Error")
            elseif Gres[k] == 1 then
                term.setTextColor(colors.red)
                term.write("  Win")
            elseif Gres[k] == 2 then
                term.write(" Lose")
            elseif Gres[k] == 3 then
                term.setTextColor(colors.white)
                term.write(" Push")
            elseif Gres[k] == 10 then
                term.write(" Bust")
            else
                term.write(" Error")
            end
        end
    end
    for index in pairs(roundPlayers) do
        finishRound(betting[index][4])
    end
    os.unloadAPI("blackjackMP/cards.lua") --Discard used deck
    sleep(7) --Allow time to see results
end
end

local function runCooldownDisplays()
    while true do
        updateCooldownDisplays()
        refreshPartialLimits()
        sleep(1)
    end
end

parallel.waitForAny(runGame, runCooldownDisplays)

end
local ok,err=pcall(function() parallel.waitForAny(function() game(table.unpack(args)) end, lb.worker) end)
if guard then guard.restore() end
os.pullEvent=originalPullEvent
if not ok then error(err,0) end
