-- Shared, PIN-free event queue. Install in the root of each game computer.
local M = {}
-- Set to the leaderboard computer ID to accept acknowledgements only from it.
local LEADERBOARD_ID = nil
local protocol, ackProtocol = 'casino_leaderboard_v1', 'casino_leaderboard_ack_v1'
local path = '/leaderboard_outbox'
-- deadline is a hidden reset for partial usage and a visible cooldown when full.
function M.limitStatus(count,deadline,maximum,now)
  count,deadline=count or 0,deadline or 0
  if deadline>0 and now>=deadline then return 0,0,0 end
  if count>=maximum then return count,deadline,math.max(1,math.ceil((deadline-now)/1000)) end
  return count,deadline,0
end
function M.limitAdvance(count,deadline,maximum,window,cooldown,anchored,now)
  local blocked
  count,deadline,blocked=M.limitStatus(count,deadline,maximum,now)
  if blocked>0 then return nil end
  if count==0 then deadline=now+window end
  count=count+1
  if count>=maximum and not anchored then deadline=now+cooldown end
  return count,deadline
end
local function load()
  if not fs.exists(path) and fs.exists(path..'.bak') then fs.move(path..'.bak',path) end
  if not fs.exists(path) then return {seq=0, events={}} end
  local f=assert(fs.open(path,'r')); local data=f.readAll(); f.close()
  local ok,value=pcall(textutils.unserialize,data)
  assert(ok and type(value)=='table' and type(value.events)=='table', 'Leaderboard outbox is damaged; keep it for recovery')
  return value
end
local state=load()
local function save()
  local f=assert(fs.open(path..'.new','w')); f.write(textutils.serialize(state)); f.close()
  if fs.exists(path..'.bak') then fs.delete(path..'.bak') end
  if fs.exists(path) then fs.move(path,path..'.bak') end
  fs.move(path..'.new',path)
end
function M.record(game, id, name, bet, payout, balance, stableKey)
  if type(id)~='number' then return end
  local eventId
  if stableKey then
    eventId=tostring(os.getComputerID())..':poker:'..stableKey..':'..id
    for _,pending in ipairs(state.events) do if pending.id==eventId then return end end
  else
    state.seq=state.seq+1
    eventId=tostring(os.getComputerID())..':'..tostring(state.seq)
  end
  local event={id=eventId, account=id,
    game=game, name=name, bet=bet, payout=payout, balance=balance,
    time=os.epoch('utc')}
  state.events[#state.events+1]=event
  save()
end
function M.balance(id,name,balance)
  if type(balance)=='number' then M.record(nil,id,name,nil,nil,balance) end
end
function M.worker()
  while true do
    local open=false
    for _,side in ipairs(peripheral.getNames()) do
      if rednet.isOpen(side) then open=true; break end
    end
    if open then for _,event in ipairs(state.events) do rednet.broadcast(event,protocol) end end
    local timer=os.startTimer(1)
    while true do
      local event,sender,message,protocolName=os.pullEventRaw()
      if event=='timer' and sender==timer then break end
      if event=='rednet_message' and protocolName==ackProtocol and (not LEADERBOARD_ID or sender==LEADERBOARD_ID) and type(message)=='string' then
        for i,pending in ipairs(state.events) do
          if pending.id==message then table.remove(state.events,i); save(); break end
        end
      end
    end
  end
end

-- Install only for games that do not already handle terminate themselves.
-- Their main loop calls pullEvent, while other coroutines ignore Ctrl+T.
function M.exitGuard(canExit)
  local original=os.pullEvent
  local unpackValues=table.unpack or unpack
  os.pullEvent=function(filter)
    while true do
      local event={os.pullEventRaw(filter)}
      if event[1]~='terminate' then return unpackValues(event) end
    end
  end
  local ctrl=false
  local function prompt()
    local previous=term.redirect(term.native())
    term.setBackgroundColor(colors.black); term.setTextColor(colors.white)
    term.clear(); term.setCursorPos(1,1)
    if not canExit() then
      print('Finish the current round before exiting.')
      term.redirect(previous)
      return false
    end
    print('Administrator exit')
    write('Password: ')
    local password=read('*')
    term.clear(); term.setCursorPos(1,1); term.redirect(previous)
    return password=='Filipp'
  end
  return {
    restore=function() os.pullEvent=original end,
    pullEvent=function()
      while true do
        local event={os.pullEventRaw()}
        if event[1]=='key' and (event[2]==keys.leftCtrl or event[2]==keys.rightCtrl) then ctrl=true
        elseif event[1]=='key_up' and (event[2]==keys.leftCtrl or event[2]==keys.rightCtrl) then ctrl=false end
        if event[1]=='terminate' or (event[1]=='key' and ctrl and event[2]==keys.r) then
          ctrl=false
          if prompt() then return 'casino_admin_exit' end
        else return unpackValues(event) end
      end
    end,
  }
end
return M
