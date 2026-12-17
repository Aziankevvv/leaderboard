-- Casino leaderboard for CC:Tweaked. Monitor: 5 wide x 3 high.
-- Password prompt on the computer only. No nested event loop: even while
-- typing, payment confirmations and peripheral events keep being handled.
local admin={}
do
  local salt="4c3ce89f824c035e003a"
  local verifier="6af291346149fb8891ae5b6c93894f3e426be59cdebb30122e3b15be93798725"
  -- SHA-256, one block (20 salt bytes and at most 32 password bytes).
  local function matches(password)
    local x=salt..password
    if #x>52 then return false end
    local xor,band,ror,shr=bit32.bxor,bit32.band,bit32.rrotate,bit32.rshift
    local k={
      0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
      0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
      0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
      0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
      0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
      0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
      0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
      0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2,
    }
    local init={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}
    local a,b,c,d,e,f,g,h=(table.unpack or unpack)(init)
    local w,mod={},4294967296
    x=x..string.char(128)..string.rep(string.char(0),61-#x)..string.char(math.floor(#x/32),#x*8%256)
    for i=1,64 do
      if i<=16 then
        local u,v,m,n=x:byte(i*4-3,i*4)
        w[i]=((u*256+v)*256+m)*256+n
      else
        local p,q=w[i-15],w[i-2]
        w[i]=(w[i-16]+xor(ror(p,7),ror(p,18),shr(p,3))+w[i-7]+xor(ror(q,17),ror(q,19),shr(q,10)))%mod
      end
      local t=h+xor(ror(e,6),ror(e,11),ror(e,25))+xor(g,band(e,xor(f,g)))+k[i]+w[i]
      local u=xor(ror(a,2),ror(a,13),ror(a,22))+xor(band(a,b),band(a,c),band(b,c))
      a,b,c,d,e,f,g,h=(t+u)%mod,a,b,c,(d+t)%mod,e,f,g
    end
    local digest=""
    for i,n in ipairs({a,b,c,d,e,f,g,h}) do
      local v=(init[i]+n)%mod
      digest=digest..string.format("%04x%04x",math.floor(v/65536),v%65536)
    end
    return digest==verifier
  end
  local held,mode,buffer,timeout=false,nil,"",nil
  local function display(note)
    term.setCursorBlink(false)
    term.clear()
    term.setCursorPos(1,1)
    if mode then
      print(mode=="exit" and "Administrator / Exit" or "Administrator / Reboot")
      print("Enter to confirm, Tab to cancel.")
      if note then print(note) end
      term.write("Password  "..string.rep("*",#buffer))
    end
  end
  function admin.event(ev,key)
    if ev=="key_up" and (key==keys.leftCtrl or key==keys.rightCtrl) then
      held=false
      return "handled"
    end
    if ev=="key" and (key==keys.leftCtrl or key==keys.rightCtrl) then
      held=true
      return "handled"
    end
    if ev=="terminate" or (ev=="key" and held and (key==keys.t or key==keys.r)) then
      if not mode then
        mode=ev=="key" and key==keys.r and "reboot" or "exit"
        timeout=os.startTimer(30)
        display()
      end
      return "handled"
    end
    if not mode then return end
    if (ev=="timer" and key==timeout) or (ev=="key" and key==keys.tab) then
      mode,buffer,held=nil,"",false
      display()
    elseif ev=="char" and not held and #buffer<32 then
      buffer=buffer..key
      display()
    elseif ev=="key" and key==keys.backspace then
      buffer=buffer:sub(1,-2)
      display()
    elseif ev=="key" and (key==keys.enter or key==keys.numPadEnter) then
      local ok=matches(buffer)
      buffer=""
      if ok then
        local action=mode
        mode,held=nil,false
        display()
        return action
      end
      display("Incorrect password.")
    elseif ev~="char" and ev~="key" and ev~="paste" then return end
    return "handled"
  end
end


local CONFIG = {
  bankServer = 6829, -- Used to verify account lifecycle messages; never displayed.
  monitor = nil, -- nil = first connected monitor; or e.g. 'monitor_0'
  data = '/leaderboard_data',
  -- Optional allowlist: { [123] = true, [456] = true }; nil accepts all computers.
  trustedComputers = nil,
}
local PROTOCOL, ACK = 'casino_leaderboard_v1', 'casino_leaderboard_ack_v1'
local games = {'Texas Poker','Roulette','Blackjack MP','Blackjack Solo','Slot Machine','Nilgold','Luna 243','Peak Rush','Pharaoh Rise','Plinko','Dawn of Horus'}
local monitor = CONFIG.monitor and peripheral.wrap(CONFIG.monitor) or peripheral.find('monitor')
assert(monitor, 'Connect a monitor')
local monitorName = peripheral.getName(monitor)
local W,H
for _,scale in ipairs({2,1.5,1,0.5}) do
  monitor.setTextScale(scale); W,H=monitor.getSize()
  if W>=39 and H>=19 then break end
end
assert(W>=32 and H>=16, 'Monitor must have at least 32 x 16 characters at scale 0.5')
local modemCount=0
for _,name in ipairs(peripheral.getNames()) do
  if peripheral.getType(name)=='modem' then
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
db.accountLifecycle=db.accountLifecycle or {}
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
  local lifecycle=db.accountLifecycle[key]
  if lifecycle and e.time<=lifecycle.deletedAt then return true end
  if lifecycle and not lifecycle.active then return false end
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
local function accountUpdate(sender,e)
  if sender~=CONFIG.bankServer or type(e)~='table' or not number(e.account) or
    e.account<0 or e.account%1~=0 or not number(e.revision) or
    not number(e.deletedAt) or e.deletedAt>e.revision or type(e.active)~='boolean' then return false end
  local key=tostring(e.account)
  local old=db.accountLifecycle[key]
  if old and e.revision<=old.revision then return false end
  if not old or e.deletedAt>old.deletedAt then db.players[key]=nil end
  db.accountLifecycle[key]={revision=e.revision,deletedAt=e.deletedAt,active=e.active}
  save()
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
local function block(x,y,width,height,bg)
  for row=y,math.min(H,y+height-1) do
    monitor.setCursorPos(x,row); monitor.setBackgroundColor(bg)
    monitor.write(string.rep(' ',math.min(width,W-x+1)))
  end
end
local function button(x,y,width,height,title,bg,fg)
  block(x,y,width,height,bg)
  put(x+math.max(0,math.floor((width-#title)/2)),y+math.floor(height/2),title,fg or colors.white,bg)
end
local function cash(n) if n==nil then return '?' end return string.format('%+.0f',n) end
local function rate(w,l) if w+l==0 then return '--' end return string.format('%.0f%%',w*100/(w+l)) end
local function cardName(p,room) return (p.name or 'Card'):sub(1,math.max(0,room)) end
local function list(filter)
  local a={}
  for _,p in pairs(db.players) do
    if not filter or p.games[filter] then a[#a+1]=p end
  end
  table.sort(a,function(a,b)
    local x=filter and a.games[filter] or a
    local y=filter and b.games[filter] or b
    if x.net~=y.net then return x.net>y.net end
    return a.account<b.account
  end)
  return a
end
-- Serve a small public page to the game monitor from this same database.
local function sendPage(sender,q)
  if CONFIG.trustedComputers and not CONFIG.trustedComputers[sender] then return end
  if type(q)~="table" or not number(q.page) or not number(q.token)
      or type(q.mode)~="string" then return end
  local filter=({nilgold="Nilgold",luna="Luna 243",peakrush="Peak Rush",pharaoh="Pharaoh Rise",plinko="Plinko",horus="Dawn of Horus"})[q.mode]
  if q.mode~="casino" and not filter then return end
  local ranked=list(filter)
  local pages=math.max(1,math.ceil(#ranked/5))
  local page=math.max(1,math.min(pages,math.floor(q.page)))
  local rows={}
  for i=(page-1)*5+1,math.min(#ranked,page*5) do
    local p=ranked[i]
    local g=filter and p.games[filter] or p
    rows[#rows+1]={rank=i,name=cardName(p,13),account=p.account,net=g.net,
      wins=g.wins,losses=g.losses,draws=g.draws}
  end
  rednet.send(sender,{mode=q.mode,token=q.token,page=page,pages=pages,rows=rows},
    "casino_leaderboard_page_v1")
end
local function render()
  monitor.setBackgroundColor(colors.black); monitor.clear(); rows={}
  if selected and not db.players[selected] then selected=nil end
  bar(1,'CASINO  /  LEADERBOARD',colors.blue,colors.white)
  bar(2,'LIVE  -  TAP A PLAYER',colors.gray,colors.lightBlue)
  if selected and db.players[selected] then
    local p=db.players[selected]
    local suffix='  #'..p.account
    local head=math.min(8,H-#games-1)
    local first=math.max(2,math.min(4,head-3))
    if first==2 then bar(2,"",colors.black) end
    put(2,first,cardName(p,W-1-#suffix)..suffix,colors.yellow)
    local balance=p.balance and string.format('%.0f',p.balance) or '?'
    if head==4 then
      put(2,3,'TOTAL: '..cash(p.net)..'  BAL '..balance,colors.white)
    else
      put(2,first+1,'TOTAL: '..cash(p.net),p.net>=0 and colors.lime or colors.red)
      put(2,first+2,'BALANCE: '..balance,colors.white)
    end
    if head>7 then put(2,7,'W '..p.wins..'  L '..p.losses..'  D '..p.draws..'  WR '..rate(p.wins,p.losses),colors.lightBlue) end
    bar(head,W<35 and 'GAME            N WIN%     NET' or 'GAME          PLAY  WIN%     NET',colors.gray)
    for i,game in ipairs(games) do
      local s=p.games[game] or {plays=0,wins=0,losses=0,net=0}
      local line=W<35 and string.format('%-14s %2d %4s %7s',game,s.plays,rate(s.wins,s.losses),cash(s.net))
        or string.format('%-14s %3d %5s %8s',game,s.plays,rate(s.wins,s.losses),cash(s.net))
      put(2,head+i,line,s.net>=0 and colors.lime or colors.red)
    end
    if H-3>head+#games then put(2,H-3,'BAL: last known bank balance',colors.lightGray) end
    local height=math.max(1,math.min(3,H-head-#games))
    button(2,H-height+1,math.min(14,W-2),height,'< BACK',colors.blue,colors.white)
  else
    local a=list(); local perPage=math.max(1,math.floor((H-6)/3)); local pages=math.max(1,math.ceil(#a/perPage))
    page=math.max(1,math.min(page,pages))
    put(2,3,'RANK  /  CARD',colors.lightGray)
    for slot=1,perPage do
      local index=(page-1)*perPage+slot; local p=a[index]; local y=4+(slot-1)*3
      if p then
        local bg=slot%2==0 and colors.gray or colors.black
        local prefix='#'..index..' '; local suffix=' ['..p.account..']'
        local title=prefix..cardName(p,W-3-#prefix-#suffix)..suffix
        block(1,y,W,3,bg)
        put(2,y,title,index==1 and colors.yellow or colors.white,bg)
        put(2,y+1,'NET '..cash(p.net)..'  W'..p.wins..' L'..p.losses..'  '..rate(p.wins,p.losses),p.net>=0 and colors.lime or colors.red,bg)
        put(2,y+2,'BAL '..(p.balance and string.format('%.0f',p.balance) or '?')..'   DETAILS >',colors.lightBlue,bg)
        rows[y]=tostring(p.account); rows[y+1]=tostring(p.account); rows[y+2]=tostring(p.account)
      end
    end
    if #a==0 then put(2,5,'Waiting for game results...',colors.lightGray) end
    button(2,H-2,10,3,'< PREV',page>1 and colors.blue or colors.gray)
    button(W-10,H-2,10,3,'NEXT >',page<pages and colors.blue or colors.gray)
    local caption=string.format('%d / %d',page,pages)
    put(math.floor((W-#caption)/2)+1,H-1,caption,colors.white)
  end
end
render()
local pullEvent=os.pullEventRaw or os.pullEvent
while true do
  local ev={pullEvent()}
  local action=admin.event(ev[1],ev[2])
  if action=='exit' or action=='reboot' then
    monitor.setBackgroundColor(colors.black)
    monitor.clear()
    if action=='reboot' then os.reboot() end
    return
  elseif ev[1]=='rednet_message' and ev[4]=='casino_leaderboard_query_v1' then
    sendPage(ev[2],ev[3])
  elseif ev[1]=='rednet_message' and ev[4]==PROTOCOL then
    if accept(ev[2],ev[3]) then rednet.send(ev[2],ev[3].id,ACK); render() end
  elseif ev[1]=='rednet_message' and ev[4]=='casino_bank_accounts_v1' then
    if accountUpdate(ev[2],ev[3]) then render() end
  elseif ev[1]=='monitor_touch' and ev[2]==monitorName then
    local x,y=ev[3],ev[4]
    if y>=H-2 and (not selected or y>math.min(8+#games,H-1)) then
      if selected and x<=15 then selected=nil
      elseif not selected and x>=2 and x<=11 then page=page-1
      elseif not selected and x>=W-10 and x<=W-1 then page=page+1 end
    elseif not selected and rows[y] then selected=rows[y] end
    render()
  elseif ev[1]=='monitor_resize' and ev[2]==monitorName then W,H=monitor.getSize(); render() end
end
