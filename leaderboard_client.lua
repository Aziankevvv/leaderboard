-- Shared, PIN-free event queue. Install in the root of each game computer.
local M = {}
-- Set to the leaderboard computer ID to accept acknowledgements only from it.
local LEADERBOARD_ID = nil
local protocol, ackProtocol = 'casino_leaderboard_v1', 'casino_leaderboard_ack_v1'
local path = '/leaderboard_outbox'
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
    local sender,message=rednet.receive(ackProtocol,1)
    if sender and (not LEADERBOARD_ID or sender==LEADERBOARD_ID) and type(message)=='string' then
        for i,event in ipairs(state.events) do
          if event.id==message then table.remove(state.events,i); save(); break end
        end
    end
  end
end
return M
