-- Run with Lua 5.3: mocks CC:Tweaked to exercise storage, deduplication and UI.
local files, serial, nextSerial, captured = {}, {}, 0, {}
local function copy(t)
  if type(t)~='table' then return t end
  local r={} for k,v in pairs(t) do r[k]=copy(v) end return r
end
fs={}
function fs.exists(p) return files[p]~=nil end
function fs.delete(p) files[p]=nil end
function fs.move(a,b) assert(files[a]~=nil); files[b]=files[a]; files[a]=nil end
function fs.open(p,mode)
  if mode=='w' then return {write=function(s) files[p]=s end,close=function() end} end
  if not files[p] then return nil end
  return {readAll=function() return files[p] end,close=function() end}
end
textutils={serialize=function(t) nextSerial=nextSerial+1; local key=tostring(nextSerial); serial[key]=copy(t); return key end,
  unserialize=function(s) return copy(serial[s]) end}
colors={white=1,black=2,blue=4,gray=8,lightBlue=16,yellow=32,lime=64,red=128,lightGray=256}
local monitor={setTextScale=function() end,getSize=function() return 39,19 end,
  setCursorPos=function() end,setTextColor=function() end,setBackgroundColor=function() end,
  write=function(s) captured[#captured+1]=s end,clear=function() end}
peripheral={find=function(kind) if kind=='monitor' then return monitor end end,
  getName=function() return 'monitor_1' end,getNames=function() return {'back'} end,
  hasType=function(name,kind) return name=='back' and kind=='modem' end}
local ack={}
rednet={open=function() end,send=function(to,msg,protocol) ack[#ack+1]={to,msg,protocol} end}
local events={}
local function result(id,account,bet,payout)
  return {'rednet_message',12,{id='12:'..id,account=account,name='Player'..account,time=id,
    game='Roulette',bet=bet,payout=payout,balance=100+id},'casino_leaderboard_v1'}
end
events[#events+1]=result(1,1,10,20)
events[#events+1]=result(1,1,10,20) -- retry must not count twice
events[#events+1]=result(2,1,10,0)
events[#events+1]=result(3,1,10,10)
for i=4,10 do events[#events+1]=result(i,i,10,20) end
events[#events+1]={'monitor_touch','monitor_1',38,19} -- next page
events[#events+1]={'monitor_touch','monitor_1',3,4} -- select a player
os.pullEvent=function() local e=table.remove(events,1); if not e then error('TEST_DONE') end; return table.unpack(e) end
local ok,err=pcall(dofile,'leaderboard.lua')
assert(not ok and tostring(err):find('TEST_DONE',1,true),tostring(err))
local db=textutils.unserialize(files['/leaderboard_data'])
local p=db.players['1']
assert(p.wins==1 and p.losses==1 and p.draws==1 and p.net==0)
assert(p.games.Roulette.plays==3 and p.balance==103)
assert(#ack==11, 'every valid retry must be acknowledged')
local output=table.concat(captured,'\n')
assert(output:find('PAGE 2/2',1,true), 'next page was not shown')
assert(output:find('Blackjack Solo',1,true) and output:find('TOTAL:',1,true), 'detail view not shown')
print('leaderboard: aggregation, duplicate retry, balance, pagination and details OK')
