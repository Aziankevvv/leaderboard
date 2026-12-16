local lb = require('leaderboard_client')
assert(type(lb.limitAdvance)=='function' and type(lb.limitStatus)=='function' and type(lb.exitGuard)=='function', 'Leaderboard-Client veraltet: /leaderboard_client.lua aktualisieren')
local lbNames = {}
local args = {...}
local originalPullEvent = os.pullEvent
local guard
local function game(...)
-- Floppy slot machine using GregoryTheThird's NFP slot sprites.
-- The original coin/card-label flow is replaced by the Mavric bank API.

local BANK_SERVER_ID = 6829
local ATM_NAME = "floppy-slots"
local BANK_PROTOCOL = "banking"
local EXIT_PASSWORD = "Filipp"
local SOUND_VOLUME = 3.0
local WIN_CHANCE = 22.1

local BASE_BET = 5
local BET_BUTTONS = {
    {label = "-$5", amount = -5},
    {label = "CLR $5", reset = true},
    {label = "+$15", amount = 15},
    {label = "+$30", amount = 30},
    {label = "+$50", amount = 50},
    {label = "+$100", amount = 100}
}
local MAX_BET = 2000
local SPIN_LIMIT = 50
local COOLDOWN_MS = 15 * 60 * 1000
local bet = BASE_BET

local SYMBOLS = {
    {name = "diamond", file = "diamond.nfp", weight = 4, winWeight = 8, payout = 10, short = "D"},
    {name = "dollar", file = "dollar.nfp", weight = 7, winWeight = 14, payout = 8, short = "$"},
    {name = "seven", file = "7.nfp", weight = 10, winWeight = 20, payout = 6, short = "7"},
    {name = "bell", file = "bell.nfp", weight = 19, winWeight = 38, payout = 4, short = "B"},
    {name = "orange", file = "orange.nfp", weight = 20, winWeight = 40, payout = 2, short = "O"},
    {name = "none", file = "none.nfp", weight = 12, payout = 0, short = "-"}
}

local function peripheralHasType(name, wanted)
    for _, kind in ipairs({peripheral.getType(name)}) do
        if kind == wanted then return true end
    end
    return false
end

local monitorName, driveNames, modemSides, speakerName = nil, {}, {}, nil
if peripheralHasType("right", "speaker") then speakerName = "right" end
for _, name in ipairs(peripheral.getNames()) do
    if peripheralHasType(name, "monitor") and not monitorName then monitorName = name end
    if peripheralHasType(name, "drive") then table.insert(driveNames, name) end
    if peripheralHasType(name, "speaker") and not speakerName then speakerName = name end
end
for _, side in ipairs(rs.getSides()) do
    if peripheralHasType(side, "modem") then table.insert(modemSides, side) end
end

if not monitorName then error("No monitor found, including the wired modem network.") end
if #driveNames == 0 then error("No floppy drive found, including the wired modem network.") end
if #modemSides == 0 then error("No local modem found. The wireless modem should be on the left.") end
if BANK_SERVER_ID == 0 then error("Set BANK_SERVER_ID to the bank server computer ID.") end

for _, side in ipairs(modemSides) do rednet.open(side) end

local monitor = peripheral.wrap(monitorName)
local speaker = speakerName and peripheral.wrap(speakerName) or nil
monitor.setTextScale(0.5)
local previousTerm = term.redirect(monitor)
local screenW, screenH = term.getSize()
local graphicMode = screenW >= 35 and screenH >= 19

local runningPath = shell.getRunningProgram() or "slot_machine_wired.lua"
local runningDir = fs.getDir(runningPath)
local imageDir = fs.combine(runningDir, "images")
local sprites = {}
for _, symbol in ipairs(SYMBOLS) do
    local path = fs.combine(imageDir, symbol.file)
    if not fs.exists(path) then
        term.redirect(previousTerm)
        error("Missing sprite " .. path .. ". Copy the images folder beside this program.")
    end
    local file = fs.open(path, "r")
    if not file then
        term.redirect(previousTerm)
        error("Cannot open sprite " .. path .. ". Make sure it is a file, not a folder.")
    end
    local contents = file.readAll()
    file.close()
    local image = paintutils.parseImage(contents)
    if type(image) ~= "table" or #image == 0 then
        term.redirect(previousTerm)
        error("Sprite is empty or invalid: " .. path)
    end
    sprites[symbol.name] = image
end

local cardId, pin, balance = nil, "", nil
local page, status = "home", "Insert your floppy account card"
local busy = false
local pendingExit = false
os.pullEvent = function(filter)
    while true do
        local event = {os.pullEventRaw(filter)}
        if event[1] == "terminate" and busy then pendingExit = true
        elseif event[1] == "terminate" then error("Terminated", 0)
        else return (table.unpack or unpack)(event) end
    end
end
local autoSpinEnabled, autoSpinTimer, autoBlink = false, nil, false
local cardLimit = nil
local passwordPromptActive, exitAuthorized, ctrlHeld = false, false, false
local reelWindows = {
    {SYMBOLS[1], SYMBOLS[2], SYMBOLS[3]},
    {SYMBOLS[4], SYMBOLS[5], SYMBOLS[6]},
    {SYMBOLS[2], SYMBOLS[3], SYMBOLS[5]}
}
local finalSymbols = {SYMBOLS[1], SYMBOLS[2], SYMBOLS[3]}
local reelImageY = {5, 5, 5}
local backgroundFrame = 0

local function limitPath(id)
    for _, driveName in ipairs(driveNames) do
        local ok, present = pcall(disk.isPresent, driveName)
        if ok and present then
            local idOk, diskId = pcall(disk.getID, driveName)
            if idOk and diskId == id then
                local mountOk, mount = pcall(disk.getMountPath, driveName)
                if mountOk and mount then return fs.combine(mount, ".slot_spin_limit") end
            end
        end
    end
    return nil
end

local function loadCardLimit(id)
    local path = limitPath(id)
    if not path then return nil end
    if not fs.exists(path) then return {count = 0, untilTime = 0} end
    local ok, result = pcall(function()
        local file = assert(fs.open(path, "r"))
        local data = file.readAll()
        file.close()
        local count, untilTime = data:match("^(%d+),(%d+)%s*$")
        count, untilTime = tonumber(count), tonumber(untilTime)
        assert(count and count <= SPIN_LIMIT and untilTime and (count < SPIN_LIMIT or untilTime > 0))
        if count>0 and count<SPIN_LIMIT and untilTime==0 then
            untilTime=os.epoch('utc')+3600000
            local out=assert(fs.open(path,'w')); out.write(count..','..string.format('%.0f',untilTime)); out.close()
        end
        return {count = count, untilTime = untilTime}
    end)
    return ok and result or nil
end

local function remainingPause(limit)
    if not limit or limit.count < SPIN_LIMIT then return 0 end
    return math.max(0, math.ceil((limit.untilTime - os.epoch("utc")) / 1000))
end

local function limitText()
    if not cardId then return "Insert floppy" end
    if not cardLimit then return "Card limit unavailable" end
    local seconds = remainingPause(cardLimit)
    if seconds > 0 then return string.format("BREAK %02d:%02d", math.floor(seconds / 60), seconds % 60) end
    local count=lb.limitStatus(cardLimit.count,cardLimit.untilTime,SPIN_LIMIT,os.epoch('utc'))
    return "Spins left: " .. (SPIN_LIMIT - count) .. "/" .. SPIN_LIMIT
end

local function reserveSpin(id)
    if not cardLimit then return false, "Card limit unavailable" end
    if remainingPause(cardLimit) > 0 then return false, "Break in progress" end
    local nextCount,untilTime=lb.limitAdvance(cardLimit.count,cardLimit.untilTime,SPIN_LIMIT,3600000,COOLDOWN_MS,false,os.epoch('utc'))
    if not nextCount then return false, "Break in progress" end
    local path = limitPath(id)
    if not path then return false, "Floppy unavailable" end
    local ok = pcall(function()
        local file = assert(fs.open(path, "w"))
        file.write(tostring(nextCount) .. "," .. string.format("%.0f", untilTime))
        file.close()
    end)
    if not ok then cardLimit = nil; return false, "Cannot save limit to floppy" end
    cardLimit = {count = nextCount, untilTime = untilTime}
    return true
end

local function centered(y, text, foreground)
    if y < 1 or y > screenH then return end
    text = tostring(text)
    term.setTextColor(foreground or colors.white)
    term.setCursorPos(math.max(1, math.floor((screenW - #text) / 2) + 1), y)
    term.write(text:sub(1, screenW))
end

local function fillButton(x1, y1, x2, y2, label, background, foreground)
    x1, x2 = math.max(1, x1), math.min(screenW, x2)
    y1, y2 = math.max(1, y1), math.min(screenH, y2)
    if x1 > x2 or y1 > y2 then return end
    term.setBackgroundColor(background)
    term.setTextColor(foreground or colors.white)
    for y = y1, y2 do
        term.setCursorPos(x1, y)
        term.write(string.rep(" ", x2 - x1 + 1))
    end
    local tx = x1 + math.max(0, math.floor((x2 - x1 + 1 - #label) / 2))
    term.setCursorPos(tx, math.floor((y1 + y2) / 2))
    term.write(label:sub(1, x2 - tx + 1))
    term.setBackgroundColor(colors.black)
end

local function prettyBalance()
    if balance == nil then return "---" end
    return tostring(balance)
end

local function autoButtonColor()
    if not autoSpinEnabled then return colors.red end
    return autoBlink and colors.lime or colors.green
end

local function autoButtonLabel(width)
    if width >= 8 then return autoSpinEnabled and "AUTO ON" or "AUTO OFF" end
    return "AUTO"
end

local function compactAutoWidth()
    return math.min(8, math.max(4, math.floor(screenW / 3)))
end

local function randomSymbol()
    local totalWeight = 0
    for _, symbol in ipairs(SYMBOLS) do
        totalWeight = totalWeight + symbol.weight
    end

    local roll = math.random(totalWeight)
    local running = 0
    for _, symbol in ipairs(SYMBOLS) do
        running = running + symbol.weight
        if roll <= running then return symbol end
    end
    return SYMBOLS[#SYMBOLS]
end

local function randomWinningSymbol()
    local totalWeight = 0
    for _, symbol in ipairs(SYMBOLS) do
        if symbol.winWeight then
            totalWeight = totalWeight + symbol.winWeight
        end
    end

    local roll = math.random(totalWeight)
    local running = 0
    for _, symbol in ipairs(SYMBOLS) do
        if symbol.winWeight then
            running = running + symbol.winWeight
            if roll <= running then return symbol end
        end
    end
    return SYMBOLS[1]
end

local function chooseSpinResult()
    if math.random() * 100 < WIN_CHANCE then
        local winner = randomWinningSymbol()
        return {winner, winner, winner}
    end

    local result = {randomSymbol(), randomSymbol(), randomSymbol()}
    if result[1].name ~= "none" and result[2].name == result[1].name and result[3].name == result[1].name then
        repeat result[3] = randomSymbol() until result[3].name ~= result[1].name
    end
    return result
end

local function safePlayNote(instrument, volume, pitch)
    if not speaker then return end
    pcall(speaker.playNote, instrument, volume, pitch)
end

local WIN_SOUNDS = {
    orange = {instrument = "harp", pitches = {10, 14, 17}, gap = 0.14},
    bell = {instrument = "bell", pitches = {12, 16, 12}, gap = 0.24},
    seven = {instrument = "pling", pitches = {15, 18, 22, 24}, gap = 0.12},
    dollar = {instrument = "chime", pitches = {12, 19, 23}, gap = 0.16},
    diamond = {instrument = "bell", pitches = {18, 21, 24}, gap = 0.20, repeats = 3, repeatGap = 0.30}
}

local function playWinSound(symbolName)
    if not speaker then return end
    local sound = WIN_SOUNDS[symbolName]
    if not sound then return end

    local repeats = sound.repeats or 1
    for repeatCount = 1, repeats do
        for noteIndex, pitch in ipairs(sound.pitches) do
            safePlayNote(sound.instrument, SOUND_VOLUME, pitch)
            if noteIndex < #sound.pitches then sleep(sound.gap) end
        end
        if repeatCount < repeats then sleep(sound.repeatGap or 0.25) end
    end
end

local function playLoseSound()
    if not speaker then return end
    safePlayNote("basedrum", SOUND_VOLUME, 3)
    sleep(0.10)
    for _, pitch in ipairs({5, 4, 3, 2, 1, 0}) do
        safePlayNote("didgeridoo", SOUND_VOLUME, pitch)
        if pitch > 0 then sleep(0.14) end
    end
end

local function drawCasinoBackground()
    backgroundFrame = backgroundFrame + 1
    paintutils.drawFilledBox(1, 1, screenW, screenH, colors.black)
    local starColors = {colors.purple, colors.magenta, colors.cyan, colors.orange, colors.yellow}
    local starCount = math.min(60, math.floor(screenW * screenH / 18))
    for i = 1, starCount do
        local speed = 1 + (i % 3)
        local x = ((i * 13 + backgroundFrame * speed) % screenW) + 1
        local y = ((i * 7 + math.floor(backgroundFrame * speed / 4)) % screenH) + 1
        term.setTextColor(starColors[(i + math.floor(backgroundFrame / 4)) % #starColors + 1])
        term.setBackgroundColor(colors.black)
        term.setCursorPos(x, y)
        term.write(i % 7 == 0 and "*" or ".")
    end
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
end

local function drawPinPadCompact()
    term.setBackgroundColor(colors.black)
    term.clear()
    if cardLimit and remainingPause(cardLimit) > 0 then
        centered(1, "PLEASE WAIT", colors.orange)
        centered(2, limitText(), colors.yellow)
        return
    end
    centered(1, "1 2 3", colors.white)
    centered(2, "4 5 6", colors.white)
    centered(3, "7 8 9", colors.white)
    centered(4, "C 0 OK", colors.yellow)
end

local function drawCompactHeader()
    local autoWidth = compactAutoWidth()
    local balanceText = cardLimit and remainingPause(cardLimit) > 0 and limitText()
        or (cardId and ("$" .. prettyBalance()) or "NO DISK")
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.lightBlue)
    term.setCursorPos(1, 1)
    term.write(balanceText:sub(1, math.max(1, screenW - autoWidth)))
    fillButton(screenW - autoWidth + 1, 1, screenW, 1, autoButtonLabel(autoWidth), autoButtonColor())
end

local function drawHomeCompact()
    term.setBackgroundColor(colors.black)
    term.clear()
    drawCompactHeader()
    centered(2, "$" .. bet, colors.yellow)
    local goWidth = math.min(5, math.max(3, math.floor(screenW / 5)))
    fillButton(screenW - goWidth + 1, 2, screenW, 2, "GO", colors.blue)

    local third = math.floor(screenW / 3)
    local compactLabels = {"-5", "CLR", "+15", "+30", "+50", "+100"}
    for i, button in ipairs(BET_BUTTONS) do
        local row = i <= 3 and 3 or 4
        local col = ((i - 1) % 3) + 1
        local left = (col - 1) * third + 1
        local right = col == 3 and screenW or col * third
        local background = button.reset and colors.gray or
            ((button.amount or 0) < 0 and colors.red or (button.amount or 0) >= 50 and colors.orange or colors.green)
        fillButton(left, row, right, row, compactLabels[i], background)
    end
end

local function drawSpinningCompact()
    term.setBackgroundColor(colors.black)
    term.clear()
    drawCompactHeader()
    for row = 1, 3 do
        centered(row + 1,
            reelWindows[1][row].short .. " " .. reelWindows[2][row].short .. " " .. reelWindows[3][row].short,
            row == 2 and colors.yellow or colors.gray)
    end
end

local function drawPinPadGraphic()
    drawCasinoBackground()
    centered(1, "FLOPPY SLOT MACHINE", colors.yellow)
    centered(2, "Card " .. tostring(cardId) .. "   PIN " .. string.rep("*", #pin), colors.white)
    centered(3, cardLimit and remainingPause(cardLimit) > 0 and limitText() or status, colors.lightGray)

    local labels = {"1", "2", "3", "4", "5", "6", "7", "8", "9", "CLR", "0", "OK"}
    local left, top = math.floor(screenW / 6) + 1, 5
    local colW = math.floor((screenW - 2 * left + 2) / 3)
    for i, label in ipairs(labels) do
        local row, col = math.floor((i - 1) / 3), (i - 1) % 3
        local x1 = left + col * colW
        local x2 = (col == 2) and (screenW - left + 1) or (x1 + colW - 1)
        local y1 = top + row * 2
        fillButton(x1, y1, x2, y1 + 1, label,
            label == "OK" and colors.green or (label == "CLR" and colors.red or colors.gray))
    end
end

local function drawGraphicMachine()
    drawCasinoBackground()
    centered(1, "FLOPPY SLOT MACHINE   BALANCE $" .. prettyBalance(), colors.yellow)
    centered(2, status, colors.white)

    local cellW = math.floor(screenW / 3)
    local spriteW, reelTop, reelBottom = 8, 3, 12
    local reelX = {
        math.floor((cellW - spriteW) / 2) + 1,
        cellW + math.floor((cellW - spriteW) / 2) + 1,
        cellW * 2 + math.floor((cellW - spriteW) / 2) + 1
    }
    for reel = 1, 3 do
        local panelLeft = (reel - 1) * cellW + 1
        local panelRight = reel == 3 and screenW or reel * cellW
        paintutils.drawBox(panelLeft, reelTop, panelRight, reelBottom, colors.gray)
    end
    local paylineY = 8
    paintutils.drawLine(1, paylineY, screenW, paylineY, colors.orange)
    for reel = 1, 3 do
        paintutils.drawImage(sprites[finalSymbols[reel].name], reelX[reel], reelImageY[reel])
    end
    local betY = screenH - 5
    local cell = math.floor(screenW / #BET_BUTTONS)
    for i, button in ipairs(BET_BUTTONS) do
        local x1 = (i - 1) * cell + 1
        local x2 = i == #BET_BUTTONS and screenW or i * cell
        local amount = button.amount or 0
        local background = button.reset and colors.gray or
            (amount < 0 and colors.red or (amount >= 100 and colors.orange or colors.green))
        fillButton(x1, betY, x2, betY + 1, button.label, background)
    end
    centered(screenH - 3, limitText(), colors.yellow)
    local controlSplit = math.floor(screenW / 2)
    fillButton(1, screenH - 1, controlSplit, screenH, "SPIN  $" .. bet, colors.blue)
    fillButton(controlSplit + 1, screenH - 1, screenW, screenH,
        autoButtonLabel(screenW - controlSplit), autoButtonColor())
end

local function draw()
    if graphicMode then
        term.setBackgroundColor(colors.black)
        term.setTextColor(colors.white)
        term.clear()
        if page == "pin" then drawPinPadGraphic() else drawGraphicMachine() end
    elseif page == "pin" then
        drawPinPadCompact()
    elseif page == "spin" then
        drawSpinningCompact()
    else
        drawHomeCompact()
    end
end

local function drawExitPasswordPrompt(inputLength, message)
    paintutils.drawFilledBox(1, 1, screenW, screenH, colors.black)
    if screenH >= 10 then
        centered(2, "SLOT MACHINE LOCKED", colors.orange)
        centered(6, "Enter exit password", colors.white)
        centered(8, string.rep("*", inputLength), colors.yellow)
        centered(10, message or "ENTER to confirm", colors.lightGray)
    else
        centered(1, "LOCKED", colors.orange)
        centered(2, string.rep("*", inputLength), colors.yellow)
        centered(3, message or "ENTER = OK", colors.lightGray)
    end
end

local function requestExitPassword()
    passwordPromptActive = true
    local input = ""
    drawExitPasswordPrompt(0)
    while true do
        local event, value = os.pullEventRaw()
        if event == "char" then
            input = input .. value
        elseif event == "key" and value == keys.backspace then
            input = input:sub(1, -2)
        elseif event == "key" and value == keys.enter then
            if input == EXIT_PASSWORD then
                exitAuthorized = true
                passwordPromptActive = false
                paintutils.drawFilledBox(1, 1, screenW, screenH, colors.black)
                centered(math.max(1, math.floor(screenH / 2)), "Machine unlocked", colors.lime)
                term.redirect(previousTerm)
                return true
            end
            passwordPromptActive = false
            status = "Exit denied - incorrect password"
            draw()
            return false
        end
        drawExitPasswordPrompt(#input)
    end
end

local function readCardId()
    for _, driveName in ipairs(driveNames) do
        local ok, present = pcall(disk.isPresent, driveName)
        if ok and present then
            local idOk, id = pcall(disk.getID, driveName)
            if idOk and id ~= nil then local nameOk,name=pcall(disk.getLabel,driveName); if nameOk then lbNames[id]=name end; return id end
        end
    end
    return nil
end

local function queryBalance()
    rednet.send(BANK_SERVER_ID, {"bal", cardId, ATM_NAME, pin}, BANK_PROTOCOL)
    local sender, response = rednet.receive(BANK_PROTOCOL, 5)
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" or response[1] ~= "balR" then
        return false, "No valid balance reply from the bank server"
    end
    return response[2] == true, tostring(response[3])
end

local function bankTransaction(kind, amount, account, accountPin)
    rednet.send(BANK_SERVER_ID, {kind, account or cardId, amount, ATM_NAME, accountPin or pin}, BANK_PROTOCOL)
    local sender, response = rednet.receive(BANK_PROTOCOL, 5)
    local expected = kind == "wit" and "witR" or "depR"
    if sender ~= BANK_SERVER_ID or type(response) ~= "table" or response[1] ~= expected then
        return false, "No valid transaction reply from the bank server"
    end
    return response[2] == true, tostring(response[3])
end

local function affordableBetLimit()
    local limit = MAX_BET
    if balance ~= nil then
        local affordable = math.floor(balance / BASE_BET) * BASE_BET
        limit = math.min(limit, math.max(BASE_BET, affordable))
    end
    return limit
end

local function adjustBet(index)
    local button = BET_BUTTONS[index]
    local limit = affordableBetLimit()
    if button.reset then
        bet = BASE_BET
        status = "Bet cleared to $" .. BASE_BET
    else
        local amount = button.amount
        bet = math.min(bet, limit)
        if amount < 0 then
            bet = math.max(BASE_BET, bet + amount)
        else
            bet = math.min(bet + amount, limit)
        end
        status = (amount < 0 and "Bet decreased by $" or "Bet increased by $") ..
            math.abs(amount) .. " to $" .. bet
    end
end

local function matchingPrize()
    local first = finalSymbols[1]
    if first.name == "none" or finalSymbols[2].name ~= first.name or finalSymbols[3].name ~= first.name then
        return 0
    end
    return bet * first.payout
end

local function shiftReel(reel)
    reelWindows[reel][3] = reelWindows[reel][2]
    reelWindows[reel][2] = reelWindows[reel][1]
    reelWindows[reel][1] = randomSymbol()
end

local function spin()
    if busy then return end
    if autoSpinTimer then
        os.cancelTimer(autoSpinTimer)
        autoSpinTimer = nil
    end
    if not cardId then
        autoSpinEnabled = false
        status = "Insert your floppy account card"
        draw()
        return
    end
    if #pin ~= 5 or balance == nil then
        autoSpinEnabled = false
        page, status = "pin", "Enter your 5-digit PIN"
        draw()
        return
    end

    local allowed, limitError = reserveSpin(cardId)
    if not allowed then
        autoSpinEnabled = false
        status = limitError
        draw()
        return
    end

    local spinCardId, spinPin = cardId, pin
    busy, status = true, "Charging bet $" .. bet .. "..."
    draw()
    local paid, detail = bankTransaction("wit", bet, spinCardId, spinPin)
    if not paid then
        autoSpinEnabled = false
        busy, status = false, "Bet declined: " .. detail
        draw()
        return
    end
    if cardId == spinCardId and pin == spinPin then balance = tonumber(detail) end
    safePlayNote("pling", SOUND_VOLUME, 20)
    page, status = "spin", "Reels spinning..."

    local spinResult = chooseSpinResult()
    for reel = 1, 3 do
        reelWindows[reel] = {randomSymbol(), randomSymbol(), randomSymbol()}
        reelImageY[reel] = 3
    end
    local stopAt, stopped = {24, 34, 44}, {false, false, false}
    for frame = 1, 44 do
        for reel = 1, 3 do
            if not stopped[reel] then
                local remaining = stopAt[reel] - frame
                local interval = remaining > 9 and 1 or (remaining > 4 and 2 or 3)
                if frame >= stopAt[reel] then
                    stopped[reel] = true
                    reelImageY[reel] = 5
                    reelWindows[reel][2] = spinResult[reel]
                elseif frame % interval == 0 then
                    shiftReel(reel)
                    reelImageY[reel] = reelImageY[reel] + 1
                    if reelImageY[reel] > 7 then reelImageY[reel] = 3 end
                end
            end
            finalSymbols[reel] = reelWindows[reel][2]
        end
        draw()
        sleep(0.08)
    end

    local prize = matchingPrize()
    local leaderboardPaid = prize == 0
    if prize > 0 then
        status = "Winner! Crediting $" .. prize .. "..."
        draw()
        local credited, newBalance = bankTransaction("dep", prize, spinCardId, spinPin)
        if credited then
            leaderboardPaid = true
            if cardId == spinCardId and pin == spinPin then balance = tonumber(newBalance) end
            status = "WIN! $" .. prize .. " credited"
            playWinSound(finalSymbols[1].name)
        else
            status = "Payout failed: " .. newBalance
        end
    else
        status = "No match - try again"
        playLoseSound()
    end
    if leaderboardPaid then lb.record("Slot Machine",spinCardId,lbNames[spinCardId],bet,prize,(cardId==spinCardId and pin==spinPin) and balance or nil) end
    if balance ~= nil then bet = math.min(bet, affordableBetLimit()) end
    if cardId == spinCardId and pin == spinPin then
        page = "home"
    else
        page = cardId and "pin" or "home"
        status = cardId and "Card changed - enter its PIN" or "Insert your floppy account card"
    end
    if autoSpinEnabled then
        if cardId == spinCardId and pin == spinPin and balance ~= nil and balance >= bet
            and cardLimit and remainingPause(cardLimit) == 0 then
            autoSpinTimer = os.startTimer(0.75)
        else
            autoSpinEnabled = false
            autoSpinTimer = nil
            if cardId == spinCardId and balance ~= nil and balance < bet then
                status = "Auto-spin stopped: not enough balance"
            end
        end
    end
    busy = false
    if pendingExit then pendingExit=false; autoSpinEnabled=false; requestExitPassword() end
    if not exitAuthorized then draw() end
end

local function toggleAutoSpin()
    if autoSpinEnabled then
        autoSpinEnabled = false
        if autoSpinTimer then os.cancelTimer(autoSpinTimer) end
        autoSpinTimer = nil
        status = "Auto-spin disabled"
    elseif not cardId or #pin ~= 5 or balance == nil then
        status = "Insert floppy and enter PIN first"
    elseif not cardLimit then
        status = "Card limit unavailable"
    elseif remainingPause(cardLimit) > 0 then
        status = "Break in progress"
    elseif balance < bet then
        status = "Not enough balance for Auto-spin"
    else
        autoSpinEnabled = true
        autoBlink = true
        status = "Auto-spin enabled"
        if not busy then autoSpinTimer = os.startTimer(0.5) end
    end
    draw()
end

local function confirmPin()
    if #pin ~= 5 then
        status = "PIN must contain 5 digits"
        return
    end
    local ok, response = queryBalance()
    if ok then
        balance = tonumber(response)
        lb.balance(cardId,lbNames[cardId],balance)
        bet = math.min(bet, affordableBetLimit())
        page, status = "home", "PIN accepted - choose your bet"
    else
        balance, status = nil, "PIN rejected: " .. response
    end
end

local function handleCompactPinTouch(x, y)
    if cardLimit and remainingPause(cardLimit) > 0 then return end
    local col = math.min(3, math.floor((x - 1) * 3 / screenW) + 1)
    if y >= 1 and y <= 3 then
        local digit = (y - 1) * 3 + col
        if #pin < 5 then pin = pin .. tostring(digit) end
    elseif y == 4 then
        if col == 1 then pin = ""
        elseif col == 2 and #pin < 5 then pin = pin .. "0"
        elseif col == 3 then confirmPin() end
    end
end

local function handleGraphicPinTouch(x, y)
    local left, top = math.floor(screenW / 6) + 1, 5
    local colW = math.floor((screenW - 2 * left + 2) / 3)
    local row = math.floor((y - top) / 2) + 1
    local col = math.min(3, math.floor((x - left) / colW) + 1)
    if row < 1 or row > 4 or col < 1 or col > 3 then return end
    local index = (row - 1) * 3 + col
    if index == 10 then pin = ""
    elseif index == 11 then
        if #pin < 5 then pin = pin .. "0" end
    elseif index == 12 then confirmPin()
    elseif #pin < 5 then pin = pin .. tostring(index) end
end

local function touchLoop()
    draw()
    while true do
        local event, side, x, y = os.pullEvent()
        if event == "key" and (side == keys.leftCtrl or side == keys.rightCtrl) then
            ctrlHeld = true
        elseif event == "key_up" and (side == keys.leftCtrl or side == keys.rightCtrl) then
            ctrlHeld = false
        elseif event == "key" and ctrlHeld and side == keys.r then
            if requestExitPassword() then return end
        elseif event == "timer" and autoSpinTimer == side then
            autoSpinTimer = nil
            if autoSpinEnabled and not busy then spin() end
        elseif event == "monitor_touch" and side == monitorName and not busy then
            if page == "pin" then
                if graphicMode then handleGraphicPinTouch(x, y) else handleCompactPinTouch(x, y) end
            elseif graphicMode then
                if y == screenH - 5 or y == screenH - 4 then
                    local cell = math.floor(screenW / #BET_BUTTONS)
                    local index = math.min(#BET_BUTTONS, math.floor((x - 1) / cell) + 1)
                    adjustBet(index)
                elseif y >= screenH - 1 and x <= math.floor(screenW / 2) then
                    spin()
                end
            elseif y == 2 and x > screenW - math.min(5, math.max(3, math.floor(screenW / 5))) then
                spin()
            elseif y == 3 or y == 4 then
                local third = math.floor(screenW / 3)
                local col = math.min(3, math.floor((x - 1) / third) + 1)
                local index = (y - 3) * 3 + col
                adjustBet(index)
            end
            draw()
        end
    end
end

local function autoTouchWatcher()
    while true do
        local _, side, x, y = os.pullEvent("monitor_touch")
        if side == monitorName and not passwordPromptActive and page ~= "pin" then
            local isAutoButton
            if graphicMode then
                isAutoButton = y >= screenH - 1 and x > math.floor(screenW / 2)
            else
                isAutoButton = y == 1 and x > screenW - compactAutoWidth()
            end
            if isAutoButton then toggleAutoSpin() end
        end
    end
end

local function diskWatcher()
    while true do
        local foundId = readCardId()
        if foundId ~= cardId then
            autoSpinEnabled = false
            if autoSpinTimer then os.cancelTimer(autoSpinTimer) end
            autoSpinTimer = nil
            cardId, pin, balance = foundId, "", nil
            cardLimit = cardId and loadCardLimit(cardId) or nil
            if busy then
                status = "Card changed during spin"
            else
                if cardId then
                    page, status = "pin", "Floppy detected - enter your PIN"
                else
                    page, status = "home", "Insert your floppy account card"
                end
                if not passwordPromptActive then draw() end
            end
        end
        sleep(0.25)
    end
end

local function animationLoop()
    local lastLimitText=nil
    while true do
        if autoSpinEnabled then autoBlink = not autoBlink end
        local currentLimitText=cardId and limitText() or nil
        local limitChanged=currentLimitText~=lastLimitText
        if (graphicMode or autoSpinEnabled or limitChanged or (cardLimit and cardLimit.count == SPIN_LIMIT))
            and not busy and not passwordPromptActive then draw() end
        if not busy and not passwordPromptActive then lastLimitText=currentLimitText end
        sleep(0.25)
    end
end

while not exitAuthorized do
    local ok, err = pcall(function()
        parallel.waitForAny(diskWatcher, touchLoop, animationLoop, autoTouchWatcher)
    end)
    if exitAuthorized then break end
    if not ok then
        if tostring(err):lower():find("terminated", 1, true) then
            requestExitPassword()
        else
            error(err, 0)
        end
    end
end

end
local ok,err=pcall(function() parallel.waitForAny(function() game(table.unpack(args)) end, lb.worker) end)
if guard then guard.restore() end
os.pullEvent=originalPullEvent
if not ok then error(err,0) end
