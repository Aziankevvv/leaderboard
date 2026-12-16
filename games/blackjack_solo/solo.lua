local lb = require('leaderboard_client')
assert(type(lb.limitAdvance)=='function' and type(lb.limitStatus)=='function' and type(lb.exitGuard)=='function', 'Leaderboard-Client veraltet: /leaderboard_client.lua aktualisieren')
local lbNames = {}
local args = {...}
local originalPullEvent = os.pullEvent
local guard
local function game(...)
-- Blackjack Solo for CC:Tweaked
-- Runs on one computer with a modem, the bank server, and one floppy drive.

local bankAtm = "casino_1"
local bankSide = "left"
local bankServer = 6829
local monitorSide = "top"
local responseTimeout = 5
local adminPassword = "Filipp"
local maxBet = 5000
local roundsBeforeCooldown = 20
local launchArgs = {...}
local limitsRole = launchArgs[1] or "client"
if limitsRole ~= "host" and limitsRole ~= "client" then
    error("Use: solo host  or  solo client")
end
local createLimits = dofile("/solo-limits.lua")
local limits = createLimits(limitsRole == "host")

-- Handle Ctrl+T while keeping normal event filters intact.
local originalPullEvent = os.pullEvent
local adminPromptAllowed = false
local promptingForPassword = false
local adminCtrlHeld = false
os.pullEvent = function(filter)
    while true do
        local event = {os.pullEventRaw(filter)}
        if event[1]=="key" and (event[2]==keys.leftCtrl or event[2]==keys.rightCtrl) then adminCtrlHeld=true
        elseif event[1]=="key_up" and (event[2]==keys.leftCtrl or event[2]==keys.rightCtrl) then adminCtrlHeld=false end
        local exitKey=event[1]=="key" and adminCtrlHeld and event[2]==keys.r
        if event[1] ~= "terminate" and not exitKey then
            return table.unpack(event)
        elseif adminPromptAllowed and not promptingForPassword then
            adminCtrlHeld=false
            promptingForPassword = true
            local previousTerminal = term.redirect(term.native())
            term.setBackgroundColor(colors.black)
            term.setTextColor(colors.white)
            term.clear()
            term.setCursorPos(1, 1)
            print("Blackjack admin access")
            write("Password: ")
            local password = read("*")
            term.clear()
            term.setCursorPos(1, 1)
            term.redirect(previousTerminal)
            promptingForPassword = false
            if password == adminPassword then
                return "blackjack_admin_exit"
            end
        end
    end
end

local suits = {"\3", "\4", "\5", "\6"}
local ranks = {
    {"A", 1}, {"2", 2}, {"3", 3}, {"4", 4}, {"5", 5}, {"6", 6},
    {"7", 7}, {"8", 8}, {"9", 9}, {"10", 10}, {"J", 10},
    {"Q", 10}, {"K", 10}
}

local sounds = {
    bust = {"basedrum", {12, 8}},
    win = {"pling", {16, 20}},
    lose = {"bass", {8, 5}},
    push = {"bell", {12, 12}}
}
local speaker = peripheral.find("speaker")
local monitor = peripheral.wrap(monitorSide)

if not monitor or type(monitor.setTextScale) ~= "function" then
    monitor = nil
    for _, name in ipairs(peripheral.getNames()) do
        if peripheral.getType(name) == "monitor" then
            monitor = peripheral.wrap(name)
            monitorSide = name
            break
        end
    end
end

if monitor then
    monitor.setTextScale(0.5)
    monitor.setBackgroundColor(colors.black)
    monitor.setTextColor(colors.white)
    monitor.clear()
    monitor.setCursorPos(1, 1)
    monitor.write("BLACKJACK SOLO - TOUCH")
    term.redirect(monitor)
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
    term.write("BLACKJACK SOLO - TOUCH")
else
    print("No monitor detected. Connect one above or via a wired modem.")
    print("Connected peripherals: " .. table.concat(peripheral.getNames(), ", "))
end

local function loadCardImage(name)
    local paths = {"/blackjackMP/" .. name, "/" .. name}
    for _, path in ipairs(paths) do
        if fs.exists(path) then return paintutils.loadImage(path) end
    end
    return nil
end

local cardImage = loadCardImage("card.nfp")
local cardBackImage = loadCardImage("cardBack.nfp")

local function callLimits(request)
    while true do
        local response = limits.call(request)
        if response and (response.ok or response.blocked) then return response end
        term.setBackgroundColor(colors.green)
        term.setTextColor(colors.white)
        term.clear()
        term.setCursorPos(1, 2)
        print("Shared limits unavailable.")
        print("Waiting for host...")
        sleep(2)
    end
end

local function getLimitStatus(account)
    return callLimits(limits.newRequest("status", account))
end

local function registerAccount(account)
    getLimitStatus(account)
end

local function cooldownRemaining(account)
    return getLimitStatus(account).remaining
end

local function reserveRound(account)
    local response = callLimits(limits.newRequest("reserve", account))
    return response.ok and response.token or nil
end

local function undoReservedRound(account, token)
    callLimits(limits.newRequest("undo", account, {token = token}))
end

local function finishRound(account, token)
    callLimits(limits.newRequest("finish", account, {token = token}))
end

local function playSound(name)
    local sound = sounds[name]
    if not speaker or not sound then return end
    for _, pitch in ipairs(sound[2]) do
        speaker.playNote(sound[1], 1, pitch)
        sleep(0.12)
    end
end

local function bankRequest(message, expected)
    rednet.send(bankServer, message, "banking")
    local sender, response = rednet.receive("banking", responseTimeout)
    if sender ~= bankServer or type(response) ~= "table" or response[1] ~= expected then
        return false, "No response from bank server.", "unknown"
    end
    return response[2], response[3]
end

local function getBalance(account, pin)
    return bankRequest({"bal", account, bankAtm, pin}, "balR")
end

local function withdraw(account, amount, pin)
    return bankRequest({"wit", account, amount, bankAtm, pin}, "witR")
end

local function deposit(account, amount, pin)
    return bankRequest({"dep", account, amount, bankAtm, pin}, "depR")
end

local function total(hand)
    local value, aces = 0, 0
    for _, card in ipairs(hand) do
        value = value + card.value
        if card.rank == "A" then aces = aces + 1 end
    end
    while value <= 11 and aces > 0 do
        value = value + 10
        aces = aces - 1
    end
    return value
end

local function newDeck()
    local deck = {}
    for _, suit in ipairs(suits) do
        for _, rank in ipairs(ranks) do
            deck[#deck + 1] = {rank = rank[1], value = rank[2], suit = suit}
        end
    end
    for i = #deck, 2, -1 do
        local j = math.random(i)
        deck[i], deck[j] = deck[j], deck[i]
    end
    return deck
end

local function draw(deck, hand)
    hand[#hand + 1] = table.remove(deck)
end

local function handText(hand, hideHoleCard)
    local cards = {}
    for i, card in ipairs(hand) do
        if hideHoleCard and i == 2 then
            cards[#cards + 1] = "[??]"
        else
            cards[#cards + 1] = "[" .. card.rank .. card.suit .. "]"
        end
    end
    return table.concat(cards, " ")
end

local function drawCard(x, y, card, hidden)
    if hidden then
        if cardBackImage then paintutils.drawImage(cardBackImage, x, y) end
        return
    end
    if not cardImage then return end

    paintutils.drawImage(cardImage, x, y)
    local blackSuit = card.suit == "\5" or card.suit == "\6"
    term.setBackgroundColor(colors.white)
    term.setTextColor(blackSuit and colors.black or colors.red)
    term.setCursorPos(x + 1, y + 1)
    term.write(card.rank)
    term.setCursorPos(x + 3, y + 3)
    term.write(card.suit)
    term.setCursorPos(x + (card.rank == "10" and 4 or 5), y + 5)
    term.write(card.rank)
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
end

local function drawSmallCard(x, y, card, hidden, visibleWidth)
    local cardColor = hidden and colors.purple or colors.white
    local blackSuit = card.suit == "\5" or card.suit == "\6"
    term.setBackgroundColor(cardColor)
    term.setTextColor(hidden and colors.white or (blackSuit and colors.black or colors.red))
    for row = 0, 4 do
        term.setCursorPos(x, y + row)
        term.write(string.rep(" ", visibleWidth))
    end
    term.setCursorPos(x, y)
    term.write(hidden and "?" or card.rank)
    if visibleWidth >= 3 then
        term.setCursorPos(x + 1, y + 2)
        term.write(hidden and "?" or card.suit)
    end
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
end

local function drawHand(hand, y, hideHoleCard, compact)
    local width = term.getSize()
    local count = #hand
    if count == 0 then return end
    local cardWidth = compact and 5 or 7
    local step = count == 1 and cardWidth + 1 or math.min(cardWidth + 1, math.floor((width - cardWidth) / (count - 1)))
    step = math.max(1, step)
    local firstX = math.max(1, math.floor((width - ((count - 1) * step + cardWidth)) / 2) + 1)
    for i, card in ipairs(hand) do
        local hidden = hideHoleCard and i == 2
        if compact then
            drawSmallCard(firstX + (i - 1) * step, y, card, hidden, i == count and cardWidth or math.min(step, cardWidth))
        else
            drawCard(firstX + (i - 1) * step, y, card, hidden)
        end
    end
end

local function drawTouchCell(label, column, row, background)
    local width = term.getSize()
    local left = math.floor((column - 1) * width / 3) + 1
    local right = math.floor(column * width / 3)
    local cellWidth = right - left + 1
    local text = tostring(label)
    local textX = left + math.max(0, math.floor((cellWidth - #text) / 2))

    term.setBackgroundColor(background or colors.gray)
    term.setTextColor(colors.white)
    term.setCursorPos(left, row)
    term.write(string.rep(" ", cellWidth))
    term.setCursorPos(textX, row)
    term.write(text)
    term.setBackgroundColor(colors.black)
end

local function touchNumber(prompt, masked, allowExit, progress)
    local value = ""
    local refreshTimer
    local function scheduleRefresh()
        if progress and progress.resetAt then
            refreshTimer=os.startTimer(math.max(0, (progress.resetAt-os.epoch("utc"))/1000))
        end
    end
    local function finishInput(result)
        if refreshTimer then os.cancelTimer(refreshTimer) end
        return result
    end
    scheduleRefresh()
    local width, height = term.getSize()
    local keyHeight = height >= 16 and 2 or 1
    local rowGap = height >= 19 and 1 or 0
    local firstKeyRow = height - (4 * keyHeight + 3 * rowGap) + 1
    local labels = {
        {"1", "2", "3"},
        {"4", "5", "6"},
        {"7", "8", "9"},
        {"DEL", "0", "OK"}
    }

    local function keyBounds(column, row)
        local left = math.floor((column - 1) * width / 3) + 1
        local right = math.floor(column * width / 3)
        if column < 3 and right > left then right = right - 1 end
        local top = firstKeyRow + (row - 1) * (keyHeight + rowGap)
        return left, right, top, top + keyHeight - 1
    end

    local function center(text, row, color)
        term.setTextColor(color or colors.white)
        term.setCursorPos(math.max(1, math.floor((width - #text) / 2) + 1), row)
        term.write(text)
    end

    while true do
        term.setBackgroundColor(colors.green)
        term.setTextColor(colors.white)
        term.clear()
        if allowExit then
            term.setTextColor(colors.yellow)
            term.setCursorPos(1, 1)
            term.write("BLACKJACK SOLO")
            term.setBackgroundColor(colors.red)
            term.setTextColor(colors.white)
            for y = 1, 2 do
                term.setCursorPos(width - 5, y)
                term.write("      ")
            end
            term.setCursorPos(width - 4, 1)
            term.write("EXIT")
            term.setBackgroundColor(colors.green)
        else
            center("BLACKJACK SOLO", 1, colors.yellow)
        end
        center(prompt, 3)
        center(masked and (string.rep("*", #value) .. string.rep("-", 5 - #value))
            or (#value > 0 and value or "-"), 5, colors.yellow)
        if progress then
            center("Card ID: " .. tostring(progress.card), 4, colors.white)
            center(tostring(roundsBeforeCooldown) .. "/" .. tostring(progress.left) .. " left", 6, colors.white)
            if firstKeyRow > 8 then
                center("Total played: " .. tostring(progress.played), 8, colors.white)
            end
        end

        for row = 1, 4 do
            for column = 1, 3 do
                local left, right, top, bottom = keyBounds(column, row)
                local color = colors.gray
                if row == 4 and column == 1 then color = colors.red end
                if row == 4 and column == 3 then color = colors.lime end
                term.setBackgroundColor(color)
                for y = top, bottom do
                    term.setCursorPos(left, y)
                    term.write(string.rep(" ", right - left + 1))
                end
                local label = labels[row][column]
                term.setTextColor(colors.white)
                term.setCursorPos(left + math.floor((right - left + 1 - #label) / 2), top)
                term.write(label)
            end
        end

        local event, side, x, y = os.pullEvent()
        if event == "timer" and side == refreshTimer then
            refreshTimer=nil
            local entry=getLimitStatus(progress.card)
            if entry.remaining>0 then return finishInput(nil) end
            progress.left=math.max(0,roundsBeforeCooldown-entry.rounds)
            progress.played=entry.totalRounds
            progress.resetAt=entry.resetAt
            scheduleRefresh()
        elseif event == "monitor_touch" and side == monitorSide then
            if allowExit and x >= width - 5 and y <= 2 then
                return finishInput(nil)
            end
            for row = 1, 4 do
                for column = 1, 3 do
                    local left, right, top, bottom = keyBounds(column, row)
                    if x >= left and x <= right and y >= top and y <= bottom then
                        if row == 4 and column == 1 then
                            value = string.sub(value, 1, #value - 1)
                        elseif row == 4 and column == 3 then
                            return finishInput(value)
                        elseif not masked or #value < 5 then
                            value = value .. labels[row][column]
                        end
                    end
                end
            end
        end
    end
end

local function readInput(prompt, masked, allowExit, progress)
    if monitor then
        return touchNumber(prompt, masked, allowExit, progress)
    end
    write(prompt .. " ")
    local value = read(masked and "*" or nil)
    if allowExit and string.lower(value) == "exit" then return nil end
    return value
end

local function chooseAction(canDouble)
    if not monitor then
        write("h = Hit, s = Stand")
        if canDouble then write(", d = Double") end
        write("\nYour choice: ")
        return string.lower(read())
    end

    local _, height = term.getSize()
    drawTouchCell("HIT", 1, height, colors.gray)
    drawTouchCell("STAND", 2, height, colors.green)
    drawTouchCell(canDouble and "DOUBLE" or "--", 3, height, canDouble and colors.orange or colors.gray)
    while true do
        local event, side, x, y = os.pullEvent("monitor_touch")
        if side == monitorSide and y == height then
            local column = math.min(3, math.floor((x - 1) * 3 / term.getSize()) + 1)
            if column == 1 then return "h" end
            if column == 2 then return "s" end
            if column == 3 and canDouble then return "d" end
        end
    end
end

local function waitForTouchOrEnter()
    if not monitor then
        print("\nPress Enter to continue.")
        read()
        return
    end

    local width, height = term.getSize()
    term.setCursorPos(1, height)
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
    term.write(string.rep(" ", width))
    term.setCursorPos(math.max(1, math.floor((width - 17) / 2) + 1), height)
    term.write("TOUCH TO CONTINUE")
    term.setBackgroundColor(colors.black)
    while true do
        local event, side, x, y = os.pullEvent("monitor_touch")
        if side == monitorSide and y == height then return end
    end
end

local function showTable(playerHand, dealerHand, hideHoleCard, wager, balance)
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
    term.clear()
    local width, height = term.getSize()
    local function centered(text, row)
        if row > height then return end
        term.setCursorPos(math.max(1, math.floor((width - #text) / 2) + 1), row)
        term.write(text)
    end

    centered("BLACKJACK SOLO", 1)
    centered("Balance: " .. tostring(balance) .. "  Bet: " .. tostring(wager), 2)

    if cardImage and cardBackImage and height >= 27 then
        centered("DEALER", 4)
        drawHand(dealerHand, 5, hideHoleCard)
        if not hideHoleCard then centered("Total: " .. total(dealerHand), 13) end
        centered("YOUR HAND", 15)
        drawHand(playerHand, 16, false)
        centered("Total: " .. total(playerHand), math.min(24, height - 2))
    elseif width >= 19 and height >= 18 then
        centered("DEALER" .. (hideHoleCard and "" or "  " .. total(dealerHand)), 3)
        drawHand(dealerHand, 4, hideHoleCard, true)
        centered("YOUR HAND  " .. total(playerHand), 10)
        drawHand(playerHand, 11, false, true)
    else
        centered("DEALER: " .. handText(dealerHand, hideHoleCard), 5)
        if not hideHoleCard then centered("Dealer total: " .. total(dealerHand), 6) end
        centered("YOUR HAND: " .. handText(playerHand, false), 9)
        centered("Your total: " .. total(playerHand), 10)
    end
end

local function showMessage(message, row)
    local width, height = term.getSize()
    row = math.min(row or (height - 2), height - 1)
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
    term.setCursorPos(1, row)
    term.write(string.rep(" ", width))
    term.setCursorPos(math.max(1, math.floor((width - #message) / 2) + 1), row)
    term.write(message)
end

local function readBet(balance, account)
    while true do
        local entry = getLimitStatus(account)
        if entry.remaining > 0 then return nil end
        local roundsLeft = math.max(0, roundsBeforeCooldown - entry.rounds)
        local played = entry.totalRounds
        if not monitor then
            print("Card ID: " .. tostring(account) .. "  Total played: " .. played)
            print(tostring(roundsBeforeCooldown) .. "/" .. roundsLeft .. " left before cooldown")
        end
        local progress = {card = account, played = played, left = roundsLeft, resetAt = entry.resetAt}
        local input = readInput(monitor and "MAX BET: $5000" or "Max bet $5000 (or type exit):", false, true, progress)
        if input == nil then return nil end
        local amount = tonumber(input)
        if amount and amount > 0 and amount <= maxBet
            and (amount == math.floor(amount) or amount == balance) then
            return amount
        end
        print("Enter a positive whole number up to $5000.")
        sleep(2)
    end
end

local function waitForAccount()
    term.setBackgroundColor(colors.green)
    term.setTextColor(colors.white)
    term.clear()
    local width, height = term.getSize()
    local function centered(text, row, color)
        if row > height then return end
        term.setTextColor(color or colors.white)
        term.setCursorPos(math.max(1, math.floor((width - #text) / 2) + 1), row)
        term.write(text)
    end

    centered("*  BLACKJACK  *", 2, colors.yellow)
    centered("SOLO TABLE", 4)
    if width >= 19 and height >= 16 then
        local center = math.floor(width / 2)
        drawSmallCard(center - 6, 6, {rank = "A", suit = "\5"}, false, 5)
        drawSmallCard(center + 1, 6, {rank = "K", suit = "\3"}, false, 5)
        centered("INSERT BANK CARD", 12, colors.yellow)
        centered("to join the table", 14)
        centered("MAX BET: $5000", math.min(16, height - 2), colors.yellow)
        centered("Made by Aziankevvv", height - 1, colors.lightGray)
    else
        centered("Insert bank card", 6, colors.yellow)
        centered("MAX BET: $5000", math.min(8, height), colors.yellow)
    end
    while true do
        adminPromptAllowed = true
        local event, side = os.pullEvent()
        adminPromptAllowed = false
        if event == "blackjack_admin_exit" then
            return nil
        elseif event == "disk" then
            local account = disk.getID(side)
            local nameOk,name=pcall(disk.getLabel,side); if account and nameOk then lbNames[account]=name end
            disk.eject(side)
            if account then
                registerAccount(account)
                return account
            end
            centered("Invalid card. Try another.", math.min(16, height), colors.red)
        end
    end
end

local function waitForCooldown(account)
    local width, height = term.getSize()
    local shown = nil
    while true do
        local remaining = cooldownRemaining(account)
        if remaining <= 0 then return account end

        if remaining ~= shown then
            term.setBackgroundColor(colors.green)
            term.setTextColor(colors.white)
            term.clear()
            local function centered(text, row, color)
                if row > height then return end
                term.setTextColor(color or colors.white)
                term.setCursorPos(math.max(1, math.floor((width - #text) / 2) + 1), row)
                term.write(text)
            end
            centered("BLACKJACK SOLO", 2, colors.yellow)
            centered("COOLDOWN", 5, colors.yellow)
            centered("20 rounds played", 7)
            centered(string.format("Time left: %02d:%02d", math.floor(remaining / 60), remaining % 60), 9)
            centered("Insert another bank card", 12)
            centered("MAX BET: $5000", math.min(14, height), colors.yellow)
            shown = remaining
        end

        local timer = os.startTimer(1)
        adminPromptAllowed = true
        local event, side = os.pullEvent()
        adminPromptAllowed = false
        os.cancelTimer(timer)
        if event == "blackjack_admin_exit" then
            return nil
        elseif event == "disk" then
            local otherAccount = disk.getID(side)
            disk.eject(side)
            if otherAccount then
                registerAccount(otherAccount)
                account = otherAccount
                shown = nil
            end
        end
    end
end

local function playRound(account, pin, balance)
    if cooldownRemaining(account) > 0 then return false, balance end
    local wager = readBet(balance, account)
    if wager == nil then return false, balance end

    local roundToken = reserveRound(account)
    if not roundToken then
        print("Cooldown active. Please reinsert card.")
        sleep(2)
        return false, balance
    end
    local success, result, bankStatus = withdraw(account, wager, pin)
    if not success then
        if bankStatus == "unknown" then
            -- The bank may have processed the request despite the missing reply.
            finishRound(account, roundToken)
        else
            undoReservedRound(account, roundToken)
        end
        print("Bet withdrawal failed: " .. tostring(result))
        sleep(2)
        return true, balance
    end

    balance = balance - wager
    local deck = newDeck()
    local playerHand, dealerHand = {}, {}
    draw(deck, playerHand)
    draw(deck, dealerHand)
    draw(deck, playerHand)
    draw(deck, dealerHand)

    while total(playerHand) < 21 do
        showTable(playerHand, dealerHand, true, wager, balance)
        local canDouble = #playerHand == 2 and balance >= wager and wager * 2 <= maxBet
        local choice = chooseAction(canDouble)
        if choice == "h" then
            draw(deck, playerHand)
        elseif choice == "s" then
            break
        elseif choice == "d" and canDouble then
            local doubleOK, doubleResult = withdraw(account, wager, pin)
            if doubleOK then
                balance = balance - wager
                wager = wager * 2
                draw(deck, playerHand)
                break
            else
                print("Double failed: " .. tostring(doubleResult))
                sleep(2)
            end
        else
            print("Please enter h, s or d.")
            sleep(1)
        end
    end

    local outcome, payout
    if total(playerHand) > 21 then
        outcome, payout = "bust", 0
    else
        while total(dealerHand) < 17 do draw(deck, dealerHand) end
        if total(dealerHand) > 21 or total(playerHand) > total(dealerHand) then
            outcome = "win"
            payout = wager * 2
        elseif total(playerHand) == total(dealerHand) then
            outcome, payout = "push", wager
        else
            outcome, payout = "lose", 0
        end
    end

    showTable(playerHand, dealerHand, false, wager, balance)
    if outcome == "bust" then
        showMessage("BUST! Bet lost.", 1)
    elseif outcome == "win" then
        showMessage("YOU WIN! Payout: " .. tostring(payout), 1)
    elseif outcome == "push" then
        showMessage("PUSH! Bet returned.", 1)
    else
        showMessage("YOU LOSE. Dealer wins.", 1)
    end
    playSound(outcome)

    local leaderboardPaid = payout == 0
    if payout > 0 then
        local paid, depositResult = deposit(account, payout, pin)
        if paid then
            leaderboardPaid = true
            balance = balance + payout
            showMessage("Paid. Balance: " .. tostring(balance), 2)
        else
            showMessage("Error: " .. tostring(depositResult), 2)
        end
    end
    if leaderboardPaid then lb.record("Blackjack Solo",account,lbNames[account],wager,payout,balance) end
    finishRound(account, roundToken)
    waitForTouchOrEnter()
    return true, balance
end

if not peripheral.find("modem") then
    error("A modem is required to connect to the bank server.")
end
rednet.open(bankSide)
-- Also open directly attached network modems, if the bank and the other
-- blackjack computer use different links.
for _, side in ipairs({"left", "right", "top", "bottom", "front", "back"}) do
    if peripheral.getType(side) == "modem" and not rednet.isOpen(side) then
        rednet.open(side)
    end
end
math.randomseed(os.epoch("utc"))

local function runGame()
    if limitsRole == "client" then
        -- Merge this computer's old local counters only once on the host.
        callLimits(limits.importLocal())
    end
    while true do
        local account = waitForAccount()
        if not account then break end
        account = waitForCooldown(account)
        if not account then break end
        term.clear()
        print("Bank account: " .. tostring(account))
        local pin = readInput("PIN (5 digits):", true)
        if not string.match(pin, "^%d%d%d%d%d$") then
            print("The PIN must be exactly 5 digits.")
            sleep(2)
        else
            local success, balance = getBalance(account, pin)
            if success then
                lb.balance(account,lbNames[account],tonumber(balance))
                local keepPlaying = true
                while keepPlaying do
                    local continueGame
                    continueGame, balance = playRound(account, pin, tonumber(balance) or 0)
                    keepPlaying = continueGame and balance > 0 and cooldownRemaining(account) == 0
                end
            else
                print("Bank account unavailable: " .. tostring(balance))
                sleep(2)
            end
        end
    end
end

if limitsRole == "host" then
    limits.host()
    parallel.waitForAny(runGame, limits.serve)
    rednet.unhost("blackjack_solo_limits_v1")
else
    runGame()
end

os.pullEvent = originalPullEvent
term.redirect(term.native())
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
print("Blackjack closed by administrator.")

end
local ok,err=pcall(function() parallel.waitForAny(function() game(table.unpack(args)) end, lb.worker) end)
if guard then guard.restore() end
os.pullEvent=originalPullEvent
if not ok then error(err,0) end
