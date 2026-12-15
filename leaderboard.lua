-- Casino leaderboard for CC:Tweaked. Monitor: 5 wide x 3 high, scale 0.5.
local CONFIG = {
  bankServer = 6829,
  monitor = nil, -- nil = first connected monitor; or e.g. 'monitor_0'
  data = '/leaderboard_data',
  -- Optional allowlist: { [123] = true, [456] = true }; nil accepts all computers.
  trustedComputers = nil,
}
local PROTOCOL, ACK = 'casino_leaderboard_v1', 'casino_leaderboard_ack_v1'
local games = {'Texas Poker','Roulette','Blackjack MP','Blackjack Solo','Slot Machine'}
local monitor = CONFIG.monitor and peripheral.wrap(CONFIG.monitor) or peripheral.find('monitor')
assert(monitor, 'Connect a monitor')
local monitorName = peripheral.getName(monitor)
monitor.setTextScale(0.5)
local W,H=monitor.getSize()
assert(W>=32 and H>=16, 'Monitor must have at least 32 x 16 characters at scale 0.5')
local modemCount=0
for _,name in ipairs(peripheral.getNames()) do
  if (peripheral.hasType and peripheral.hasType(name,'modem')) or peripheral.getType(name)=='modem' then
    rednet.open(name); modemCount=modemCount+1
  end
end
assert(modemCount>0, 'Connect a modem')
local function load()
  if not fs.exists(CONFIG.data) and fs.exists(CONFIG.data..'.bak') then fs.move(CONFIG.data..'.bak',CONFIG.data) end
  if not fs.exists(CONFIG.data) then return {players={}, seen={}} end
  local f=assert(fs.open(CONFIG.data,'r')); local data=f.readAll(); f.close()
  local ok,value=pcall(textutils.unserialize,data)
  assert(ok and type(value)=='table' and type(value.players)=='table' and type(value.seen)=='table', 'Leaderboard data damaged; preserve the files for recovery')
  return value
end
local db=load()
local function save()
  local f=assert(fs.open(CONFIG.data..'.new','w')); f.write(textutils.serialize(db)); f.close()
  if fs.exists(CONFIG.data..'.bak') then fs.delete(CONFIG.data..'.bak') end
  if fs.exists(CONFIG.data) then fs.move(CONFIG.data,CONFIG.data..'.bak') end
  fs.move(CONFIG.data..'.new',CONFIG.data)
end
local allowed={} for _,game in ipairs(games) do allowed[game]=true end
local function number(n) return type(n)=='number' and n==n and n~=math.huge and n~=-math.huge end
local function accept(sender,e)
  if CONFIG.trustedComputers and not CONFIG.trustedComputers[sender] then return false end
  if type(e)~='table' or type(e.id)~='string' or not (e.id:match('^'..sender..':%d+$') or e.id:match('^'..sender..':poker:%d+:%d+$')) or
    not number(e.account) or e.account<0 or e.account%1~=0 or not number(e.time) then return false end
  if e.game~=nil and (not allowed[e.game] or not number(e.bet) or not number(e.payout) or e.bet<0 or e.payout<0) then return false end
  if e.balance~=nil and not number(e.balance) then return false end
  if db.seen[e.id] then return true end
  local key=tostring(e.account)
  local p=db.players[key] or {account=e.account, games={}, wins=0, losses=0, draws=0, net=0}
  db.players[key]=p
  if type(e.name)=='string' and e.name~='' and #e.name<=100 and (not p.nameTime or e.time>=p.nameTime) then
    p.name=e.name:gsub('[%c]',' '); p.nameTime=e.time
  end
  if e.balance~=nil and (not p.balanceTime or e.time>=p.balanceTime) then p.balance=e.balance; p.balanceTime=e.time end
  if e.game then
    local s=p.games[e.game] or {plays=0,wins=0,losses=0,draws=0,net=0}
    local delta=e.payout-e.bet
    local result=delta>0 and 'wins' or (delta<0 and 'losses' or 'draws')
    s.plays=s.plays+1; s[result]=s[result]+1; s.net=s.net+delta
    p.games[e.game]=s; p[result]=p[result]+1; p.net=p.net+delta
  end
  db.seen[e.id]=true
  save() -- acknowledge only after data and duplicate marker are durable
  return true
end
local page,selected=1,nil
local rows={}
local function put(x,y,text,fg,bg)
  if y<1 or y>H or x>W then return end
  monitor.setCursorPos(math.max(1,x),y)
  monitor.setTextColor(fg or colors.white); monitor.setBackgroundColor(bg or colors.black)
  monitor.write(tostring(text):sub(1,W-math.max(1,x)+1))
end
local function bar(y,text,bg,fg)
  monitor.setBackgroundColor(bg); monitor.setTextColor(fg or colors.white); monitor.setCursorPos(1,y); monitor.write((' '..text):sub(1,W)..string.rep(' ',math.max(0,W-#text-1)))
end
local function cash(n) if n==nil then return '?' end return string.format('%+.0f',n) end
local function rate(w,l) if w+l==0 then return '--' end return string.format('%.0f%%',w*100/(w+l)) end
local function cardName(p,room) return (p.name or 'Card'):sub(1,math.max(0,room)) end
local function list()
  local a={} for _,p in pairs(db.players) do a[#a+1]=p end
  table.sort(a,function(a,b) if a.net~=b.net then return a.net>b.net end return a.account<b.account end)
  return a
end
local function render()
  monitor.setBackgroundColor(colors.black); monitor.clear(); rows={}
  bar(1,'CASINO  |  LEADERBOARD',colors.blue,colors.white)
  bar(2,'Bank '..CONFIG.bankServer..'  |  LIVE',colors.gray,colors.lightBlue)
  if selected and db.players[selected] then
    local p=db.players[selected]
    local suffix='  #'..p.account
    put(2,4,cardName(p,W-1-#suffix)..suffix,colors.yellow)
    put(2,5,'TOTAL: '..cash(p.net)..'  BAL: '..(p.balance and string.format('%.0f',p.balance) or '?'),p.net>=0 and colors.lime or colors.red)
    put(2,6,'W '..p.wins..'  L '..p.losses..'  D '..p.draws..'  WR '..rate(p.wins,p.losses),colors.lightBlue)
    bar(8,'GAME          PLAY  WIN%     NET',colors.gray)
    for i,game in ipairs(games) do
      local s=p.games[game] or {plays=0,wins=0,losses=0,net=0}
      put(2,8+i,string.format('%-14s %3d %5s %8s',game,s.plays,rate(s.wins,s.losses),cash(s.net)),s.net>=0 and colors.lime or colors.red)
    end
    put(2,H-2,'BAL: last known bank balance',colors.lightGray)
    bar(H,'< BACK',colors.blue)
  else
    local a=list(); local perPage=math.max(1,math.floor((H-6)/2)); local pages=math.max(1,math.ceil(#a/perPage))
    page=math.max(1,math.min(page,pages))
    put(2,3,'RANK / CARD                NET',colors.lightGray)
    for slot=1,perPage do
      local index=(page-1)*perPage+slot; local p=a[index]; local y=4+(slot-1)*2
      if p then
        local bg=slot%2==0 and colors.gray or colors.black
        local prefix='#'..index..' '; local suffix=' ['..p.account..']'
        local title=prefix..cardName(p,W-1-#prefix-#suffix)..suffix
        bar(y,title,bg,index==1 and colors.yellow or colors.white)
        put(2,y+1,'$'..cash(p.net)..'  W'..p.wins..' L'..p.losses..' '..rate(p.wins,p.losses)..'  BAL:'..(p.balance and string.format('%.0f',p.balance) or '?'),p.net>=0 and colors.lime or colors.red,bg)
        rows[y]=tostring(p.account); rows[y+1]=tostring(p.account)
      end
    end
    if #a==0 then put(2,5,'Waiting for game results...',colors.lightGray) end
    bar(H,string.format('< PREV    PAGE %d/%d    NEXT >',page,pages),colors.blue)
  end
end
render()
while true do
  local ev={os.pullEvent()}
  if ev[1]=='rednet_message' and ev[4]==PROTOCOL then
    if accept(ev[2],ev[3]) then rednet.send(ev[2],ev[3].id,ACK); render() end
  elseif ev[1]=='monitor_touch' and ev[2]==monitorName then
    local x,y=ev[3],ev[4]
    if y==H then
      if selected then selected=nil elseif x<=math.floor(W/2) then page=page-1 else page=page+1 end
    elseif not selected and rows[y] then selected=rows[y] end
    render()
  elseif ev[1]=='monitor_resize' and ev[2]==monitorName then W,H=monitor.getSize(); render() end
end
