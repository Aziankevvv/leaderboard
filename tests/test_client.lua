local files,values,seq={}, {}, 0
local function copy(t) if type(t)~='table' then return t end local r={} for k,v in pairs(t) do r[k]=copy(v) end return r end
fs={exists=function(p) return files[p]~=nil end,delete=function(p) files[p]=nil end,
  move=function(a,b) assert(files[a]); files[b]=files[a]; files[a]=nil end,
  open=function(p,m)
    if m=='w' then return {write=function(s) files[p]=s end,close=function() end} end
    if files[p] then return {readAll=function() return files[p] end,close=function() end} end
  end}
textutils={serialize=function(t) seq=seq+1; local k=tostring(seq); values[k]=copy(t); return k end,
  unserialize=function(s) return copy(values[s]) end}
os.getComputerID=function() return 12 end
os.epoch=function() return 100 end
peripheral={getNames=function() return {'back'} end}
local transmissions={}
rednet={isOpen=function() return true end,broadcast=function(e,p) transmissions[#transmissions+1]=copy(e) end,
  receive=function() if #transmissions>1 then error('TEST_DONE') end; return nil end}
local client=dofile('leaderboard_client.lua')
client.record('Texas Poker',7,'Alice',10,20,nil,42)
client.record('Texas Poker',7,'Alice',10,20,nil,42)
assert(#textutils.unserialize(files['/leaderboard_outbox']).events==1, 'same poker result queued twice')
local ok,err=pcall(client.worker)
assert(not ok and tostring(err):find('TEST_DONE',1,true))
assert(#transmissions==2 and transmissions[1].id==transmissions[2].id, 'offline retry changes ID')
local reloaded=dofile('leaderboard_client.lua')
assert(#textutils.unserialize(files['/leaderboard_outbox']).events==1, 'pending event lost after restart')
rednet.receive=function() if #transmissions>2 then return 99,transmissions[3].id end end
rednet.broadcast=function(e,p) transmissions[#transmissions+1]=copy(e) end
local receives=0
rednet.receive=function() receives=receives+1; if receives==1 then return 99,transmissions[#transmissions].id end; error('TEST_DONE') end
ok,err=pcall(reloaded.worker)
assert(not ok and tostring(err):find('TEST_DONE',1,true))
assert(#textutils.unserialize(files['/leaderboard_outbox']).events==0, 'acknowledged event not removed')
print('client: persistent queue, retries, stable poker IDs and acknowledgements OK')
