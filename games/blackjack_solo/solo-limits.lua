-- Shared round limits for the solo blackjack machines.
-- Start exactly one machine as host; every other machine is a client.
local protocol = "blackjack_solo_limits_v1"
local replyProtocol = "blackjack_solo_limits_reply_v1"
local hostname = "blackjack_solo_limits"
local limitsFile = "/blackjack_solo_limits.dat"
local maxRounds = 20
local cooldownMillis = 20 * 60 * 1000

-- dofile runs this module without the shell's require in ComputerCraft 1.89.
local function limitStatus(count, deadline, maximum, now)
    count, deadline = count or 0, deadline or 0
    if deadline > 0 and now >= deadline then return 0, 0, 0 end
    if count >= maximum then return count, deadline, math.max(1, math.ceil((deadline - now) / 1000)) end
    return count, deadline, 0
end

local function loadFile()
    if not fs.exists(limitsFile) then return {} end
    local file = fs.open(limitsFile, "r")
    if not file then error("Cannot read " .. limitsFile) end
    local content = file.readAll()
    file.close()
    local ok, data = pcall(textutils.unserialize, content)
    if not ok or type(data) ~= "table" then error("Invalid cooldown data in " .. limitsFile) end
    return data
end

return function(isHost)
    local data = isHost and loadFile() or nil
    local serverId = isHost and os.getComputerID() or nil
    local sequence = 0
    local limits = {}

    local function save()
        local file = fs.open(limitsFile, "w")
        if not file then error("Cannot save " .. limitsFile) end
        file.write(textutils.serialize(data))
        file.close()
    end

    local function entryFor(account)
        local key = tostring(account)
        if not data[key] then
            data[key] = {rounds = 0, totalRounds = 0}
            save()
        end
        local entry=data[key]
        if (entry.rounds or 0)>0 and not entry.untilTime then entry.untilTime=os.epoch('utc')+3600000; save() end
        return entry
    end

    local function remaining(entry)
        if not entry.untilTime then return 0 end
        local count,deadline,seconds=limitStatus(entry.rounds,entry.untilTime,maxRounds,os.epoch('utc'))
        if seconds>0 then return seconds end
        if count>0 then return 0 end
        if entry.pending and next(entry.pending) then return (entry.rounds or 0)>=maxRounds and 1 or 0 end
        entry.totalRounds = entry.totalRounds or entry.rounds or 0
        entry.rounds = 0
        entry.untilTime = nil
        entry.windowUntil = nil
        entry.pending = nil
        save()
        return 0
    end

    local function process(sender, request)
        if request.action == "import" then
            data.__imports = data.__imports or {}
            local source = tostring(sender)
            if not data.__imports[source] then
                for card, entry in pairs(data) do
                    if tonumber(card) and type(entry) == "table" then remaining(entry) end
                end
                for card, old in pairs(request.entries or {}) do
                    if tonumber(card) and type(old) == "table" then
                        local entry = data[card] or {rounds = 0, totalRounds = 0}
                        data[card] = entry
                        local oldRounds = math.max(0, tonumber(old.rounds) or 0)
                        local oldUntil = tonumber(old.untilTime) or 0
                        if oldUntil > 0 and oldUntil <= os.epoch("utc") then oldRounds = 0 end
                        local currentRounds = entry.rounds or 0
                        local currentTotal = entry.totalRounds or currentRounds
                        entry.rounds = currentRounds + oldRounds
                        entry.totalRounds = currentTotal + math.max(0, tonumber(old.totalRounds or old.rounds) or 0)
                        if entry.rounds >= maxRounds then
                            entry.untilTime = math.max(entry.untilTime or 0, oldUntil, os.epoch("utc") + cooldownMillis)
                        elseif entry.rounds>0 then
                            entry.untilTime = math.max(entry.untilTime or 0, oldUntil, os.epoch('utc')+3600000)
                        end
                    end
                end
                data.__imports[source] = true
                save()
            end
            return {ok = true}
        end

        if type(request.account) ~= "number" or request.account < 0 then
            return {ok = false, error = "Invalid card ID"}
        end
        local entry = entryFor(request.account)
        local seconds = remaining(entry)
        if request.action == "status" then
            return {ok = true, remaining = seconds, rounds = entry.rounds or 0,
                totalRounds = entry.totalRounds or entry.rounds or 0,
                resetAt = (entry.rounds or 0) < maxRounds and entry.untilTime or nil}
        elseif request.action == "reserve" then
            entry.pending = entry.pending or {}
            if entry.pending[request.id] then return {ok = true, token = request.id} end
            if seconds > 0 or (entry.rounds or 0) >= maxRounds then
                return {ok = false, blocked = true, remaining = seconds}
            end
            entry.rounds = (entry.rounds or 0) + 1
            entry.totalRounds = (entry.totalRounds or (entry.rounds - 1)) + 1
            entry.pending[request.id] = true
            if entry.rounds==1 then entry.untilTime=os.epoch('utc')+3600000 end
            if entry.rounds >= maxRounds then entry.windowUntil=entry.untilTime; entry.untilTime = os.epoch("utc") + cooldownMillis end
            save()
            return {ok = true, token = request.id}
        elseif request.action == "undo" or request.action == "finish" then
            if entry.pending and entry.pending[request.token] then
                entry.pending[request.token] = nil
                if request.action == "undo" then
                    entry.rounds = math.max(0, (entry.rounds or 0) - 1)
                    entry.totalRounds = math.max(0, (entry.totalRounds or 0) - 1)
                    if entry.rounds==0 then entry.untilTime=nil; entry.windowUntil=nil
                    elseif entry.rounds < maxRounds and entry.windowUntil then entry.untilTime=entry.windowUntil; entry.windowUntil=nil end
                elseif (entry.rounds or 0) >= maxRounds then
                    entry.untilTime = os.epoch("utc") + cooldownMillis
                end
                save()
            end
            return {ok = true}
        end
        return {ok = false, error = "Unknown request"}
    end

    function limits.host()
        rednet.host(protocol, hostname)
    end

    function limits.serve()
        while true do
            local event, sender, request, incomingProtocol = os.pullEventRaw()
            if event == "rednet_message" and incomingProtocol == protocol and type(request) == "table"
                and type(request.id) == "string" and type(request.action) == "string" then
                local ok, response = pcall(process, sender, request)
                if not ok then
                    -- Stop the host if storage fails: never continue with unsaved counters.
                    rednet.unhost(protocol)
                    error(response)
                end
                response.id = request.id
                rednet.send(sender, response, replyProtocol)
            end
        end
    end

    function limits.newRequest(action, account, extra)
        sequence = sequence + 1
        local request = extra or {}
        request.id = tostring(os.getComputerID()) .. ":" .. tostring(os.epoch("utc")) .. ":" .. tostring(sequence)
        request.action = action
        request.account = account
        return request
    end

    function limits.call(request)
        if not serverId then serverId = rednet.lookup(protocol, hostname) end
        if not serverId then return nil end
        rednet.send(serverId, request, protocol)
        local timer = os.startTimer(3)
        local bufferedDisks = {}
        local matched = nil
        while true do
            local event = {os.pullEvent()}
            if event[1] == "disk" then
                bufferedDisks[#bufferedDisks + 1] = event
            elseif event[1] == "rednet_message" and event[2] == serverId
                and event[4] == replyProtocol and type(event[3]) == "table" and event[3].id == request.id then
                matched = event[3]
                break
            elseif event[1] == "timer" and event[2] == timer then
                break
            end
        end
        os.cancelTimer(timer)
        for _, event in ipairs(bufferedDisks) do os.queueEvent(table.unpack(event)) end
        if matched then return matched end
        if not isHost then serverId = nil end
        return nil
    end

    function limits.importLocal()
        return limits.newRequest("import", nil, {entries = loadFile()})
    end

    return limits
end
