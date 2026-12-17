local lb = require('leaderboard_client')
assert(type(lb.limitAdvance)=='function' and type(lb.limitStatus)=='function' and type(lb.exitGuard)=='function', 'Leaderboard-Client veraltet: /leaderboard_client.lua aktualisieren')
local lbNames = {}
local args = {...}
local originalPullEvent = os.pullEvent
local guard
local function game(...)
-- Roulette fuer CC: Tweaked und BlackjackMP-Banking. Siehe README.md.
local CONFIG = {
  bankServer = 6829,
  atm = "casino_1", -- Muss mit der ATM-Kennung des Banking-Servers uebereinstimmen.
  monitor = "top",
  controlMonitor = nil, -- nil: auto-detect a second monitor; or specify its side/name
  modem = "back",
  speaker = nil, -- nil: angeschlossenen Speaker automatisch suchen
  minChip = 100,
  maxPlayers = 10,
  bankTimeout = 8,
  journal = "roulette_offen.txt",
  history = "roulette_results.txt",
  limits = "/roulette_limits.txt", -- Shared by all sessions on this computer.
  names = "/roulette_card_names.txt", -- Disk labels, indexed by disk ID.
}

local C = colors
local MODES={
  single={title="SINGLE PLAYER", games=30, cooldown=30*60, limit=15000, initial=100, chips={100,200,500,1000,2500}},
  multi={title="MULTIPLAYER", games=30, cooldown=15*60, limit=50000, initial=100, chips={100,500,1000,2500,5000}},
  high={title="HIGH ROLLER", games=10, cooldown=24*60*60, initial=10000, chips={2500,5000,10000,25000,50000}, additive=true},
}
local chipColors={{C.yellow,C.black},{C.red,C.white},{C.green,C.white},{C.blue,C.white},{C.black,C.white}}
if not os.epoch then error("UTC clock required for persistent cooldowns.",0) end
local limitStates,knownIds,cardNames={},{},{}
local namesWarning=false
local function now() return os.epoch("utc") end
local function loadLimits()
  if not fs.exists(CONFIG.limits) then return end
  local ok,err=pcall(function()
    local file=assert(fs.open(CONFIG.limits,"r"))
    while true do
      local line=file.readLine(); if not line then break end
      local id,m,count,untilTime=line:match("^(%d+)|(%a+)|(%d+)|(%d+)$")
      id,count,untilTime=tonumber(id),tonumber(count),tonumber(untilTime)
      assert(id and MODES[m] and count and untilTime and count<=MODES[m].games and
        (count<MODES[m].games or untilTime>0),"invalid limit record")
      knownIds[id]=true; limitStates[id]=limitStates[id] or {}
      limitStates[id][m]={count=count,untilTime=untilTime}
    end
    file.close()
  end)
  if not ok then error("Cannot read "..CONFIG.limits..": "..tostring(err),0) end
end
local function limitState(id,m)
  local state=limitStates[id] and limitStates[id][m]
  if not state or (state.untilTime>0 and now()>=state.untilTime) then return 0,0 end
  return state.count,state.untilTime
end
local function saveLimit(id,m,count,untilTime)
  local ok,err=pcall(function()
    local f=assert(fs.open(CONFIG.limits,"a")); f.writeLine(id.."|"..m.."|"..count.."|"..string.format("%.0f",untilTime)); f.close()
  end)
  if not ok then return false,err end
  knownIds[id]=true; limitStates[id]=limitStates[id] or {}
  limitStates[id][m]={count=count,untilTime=untilTime}
  return true
end
local function limitText(id,m)
  local count,untilTime=limitState(id,m)
  if count>=MODES[m].games and untilTime>0 then
    local seconds=math.max(0,math.ceil((untilTime-now())/1000))
    return string.format("%02d:%02d:%02d",math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
  end
  return (MODES[m].games-count).."/"..MODES[m].games
end
local function locked(id,m) local count,untilTime=limitState(id,m); return count>=MODES[m].games and untilTime>0 end
loadLimits()
-- Old partial counters had no timestamp. Start a conservative window at upgrade.
for id,modes in pairs(limitStates) do
  for m,s in pairs(modes) do
    if s.count>0 and s.count<MODES[m].games and s.untilTime==0 then
      local ok,err=saveLimit(id,m,s.count,now()+(m=='high' and 86400000 or 3600000))
      if not ok then error('Cannot migrate roulette limits: '..tostring(err),0) end
    end
  end
end
-- Names are stored separately so existing limit files remain compatible.
local function loadCardNames()
  if not fs.exists(CONFIG.names) then return end
  local ok=pcall(function()
    local file=assert(fs.open(CONFIG.names,"r"))
    while true do
      local line=file.readLine(); if not line then break end
      local id,encoded=line:match("^(%d+)|(%x*)$")
      if id and #encoded%2==0 then
        local name=encoded:gsub("%x%x",function(pair) return string.char(tonumber(pair,16)) end)
        cardNames[tonumber(id)]=name~="" and name or nil
      else namesWarning=true end
    end
    file.close()
  end)
  if not ok then namesWarning=true end
end
local function saveCardName(id,name)
  if type(name)~="string" then name="" end
  name=name:gsub("[%c]"," "):sub(1,256)
  if not name:match("%S") then name="" end
  if (cardNames[id] or "")==name then return true end
  local encoded=name:gsub(".",function(ch) return string.format("%02x",string.byte(ch)) end)
  local ok=pcall(function()
    local file=assert(fs.open(CONFIG.names,"a")); file.writeLine(id.."|"..encoded); file.close()
  end)
  if ok then cardNames[id]=name~="" and name or nil else namesWarning=true end
  return ok
end
loadCardNames()
local mon = peripheral.wrap(CONFIG.monitor)
if not mon or peripheral.getType(CONFIG.monitor) ~= "monitor" then
  error("Advanced game monitor missing at " .. CONFIG.monitor, 0)
end
if not mon.isColor() then error("Please use an Advanced Monitor for the table.", 0) end
local controlName=CONFIG.controlMonitor
if not controlName then
  for _,name in ipairs(peripheral.getNames()) do
    if name~=CONFIG.monitor and peripheral.getType(name)=="monitor" then
      if controlName then error("Multiple control monitors found. Set CONFIG.controlMonitor to the correct name.",0) end
      controlName=name
    end
  end
end
if not controlName or controlName==CONFIG.monitor or peripheral.getType(controlName)~="monitor" then
  error("Connect a second Advanced Monitor for login, or set CONFIG.controlMonitor.",0)
end
local control=peripheral.wrap(controlName)
if not control or not control.isColor() then error("The control monitor must be an Advanced Monitor.",0) end
control.setTextScale(0.5)
local CW,CH=control.getSize()
if CW<15 or CH<10 then error("Control monitor must be at least 15 x 10 characters at scale 0.5.",0) end
if peripheral.getType(CONFIG.modem) ~= "modem" then
  error("Modem missing at " .. CONFIG.modem, 0)
end
mon.setTextScale(0.5)
-- Dark felt, warm brass and muted casino-red for the main table only.
local feltSpeckColor=C.brown
if mon.setPaletteColor then
  pcall(mon.setPaletteColor,C.green,0x19593C)
  pcall(mon.setPaletteColor,C.red,0xB62D3D)
  pcall(mon.setPaletteColor,C.brown,0x65402D)
  pcall(mon.setPaletteColor,C.orange,0xC79442)
  pcall(mon.setPaletteColor,C.yellow,0xE7C879)
  -- Cyan is unused by the table; repurpose it as a subtle second felt shade.
  if pcall(mon.setPaletteColor,C.cyan,0x226648) then feltSpeckColor=C.cyan end
end
local W,H = mon.getSize()
if W < 90 or H < 28 then
  error("Game monitor too small: minimum 90 x 28 at 0.5, found " .. W .. " x " .. H, 0)
end
if fs.exists(CONFIG.journal) then
  error("Unresolved bank transaction in " .. CONFIG.journal .. ". Check it manually; see README.md.", 0)
end
rednet.open(CONFIG.modem)
local speaker = CONFIG.speaker and peripheral.wrap(CONFIG.speaker) or nil
if not speaker and peripheral.find then speaker=peripheral.find("speaker") end
local function sound(instrument,volume,pitch)
  if speaker then pcall(speaker.playNote,instrument,volume,pitch) end
end
local function ballSound(tick,pitch)
  if not speaker then return end
  if speaker.playSound then
    local ok,played=pcall(speaker.playSound,"block.stone.hit",0.35,pitch)
    if not ok or played==false then sound("hat",0.5,tick) end
  else
    sound("hat",0.5,tick)
  end
end

local wheel = {0,32,15,19,4,21,2,25,17,34,6,27,13,36,11,30,8,23,10,5,24,16,33,1,20,14,31,9,22,18,29,7,28,12,35,3,26}
local red = {}
for _,n in ipairs({1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36}) do red[n]=true end
local function numberColor(n)
  if n==0 then return C.green end
  return red[n] and C.red or C.black
end
local function wins(bet,n)
  local k=bet.kind
  if k=="number" then return n==bet.value,36 end
  if n==0 then return false,0 end
  if k=="column" then return (n-1)%3+1==bet.value,3 end
  if k=="dozen" then return math.floor((n-1)/12)+1==bet.value,3 end
  if k=="low" then return n<=18,2 end
  if k=="high" then return n>=19,2 end
  if k=="even" then return n%2==0,2 end
  if k=="odd" then return n%2==1,2 end
  if k=="red" then return red[n]==true,2 end
  if k=="black" then return not red[n],2 end
  return false,0
end

-- Breite und Hoehe werden aus der Monitoraufloesung berechnet.
local wheelW=math.max(30,math.floor(W*0.34))
wheelW=math.min(wheelW,W-57)
local cellW=math.floor((W-wheelW-2)/14)
local zeroW,columnW=cellW,cellW
local boardW=cellW*12+zeroW+columnW
local bx=wheelW+2+math.floor((W-wheelW-1-boardW)/2)
local rowH=math.max(2,math.floor((H-4)/6))
local controlH=rowH
local boardY=4
local dozenY=boardY+rowH*3
local infoY=dozenY+rowH*2
local controlY=infoY+1
local wheelRX=math.floor((wheelW-4)/2)
-- Keep at least three rows beneath the wheel for its SPIN button.
local wheelRY=math.min(math.floor(wheelRX*0.8),math.floor((H-8)/2))
local wheelCX=math.floor((wheelW+1)/2)
local wheelCY=math.floor((H+3)/2)
local TWO_PI=2*math.pi
-- Lua numbers have finite precision. This is a numeric safety bound, not a table limit.
local MAX_EXACT_WAGER=math.floor(9007199254740991/36)
local hex="0123456789abcdef"
local buttons={}
local uiButtons={}
local pressedKey=nil
local pressedTimer=nil
local players={}
local sessions={}
local current=nil
local bets={}
local total=0
local chip=CONFIG.minChip
local selectedChip=1
local mode=nil
local screen="menu"
local status=namesWarning and "Could not read all card names." or (speaker and "Choose a game mode" or "Connect a Speaker for sound")
local input=""
local account=nil -- Konto der gerade ausgeworfenen Karte, bis die Anmeldung beendet ist
local cardName,cardNameRead=nil,false
local result=nil
local history={}
local historyPage=1
local limitsPage=1
local rosterPage=1
local helpOffset=1
local clockTimer=nil
local returnScreen=nil
local historyWriteFailed=false
local rotation,ballAngle=0,0
-- CASINO_ANIMATED_FELT_V1: deterministic decoration; never consumes game RNG.
local backgroundFrame=0
local backgroundInterval=0.35

local function rect(x,y,w,h,bg)
  if w<=0 or h<=0 then return end
  mon.setBackgroundColor(bg)
  for yy=y,y+h-1 do mon.setCursorPos(x,yy); mon.write(string.rep(" ",w)) end
end
local function label(x,y,w,s,fg,bg)
  if y<1 or y>H or w<=0 then return end
  s=tostring(s):sub(1,w)
  mon.setCursorPos(x+math.floor((w-#s)/2),y)
  mon.setBackgroundColor(bg); mon.setTextColor(fg); mon.write(s)
end
local font={
  ["0"]={"111","101","101","101","111"}, ["1"]={"010","110","010","010","111"},
  ["2"]={"111","001","111","100","111"}, ["3"]={"111","001","111","001","111"},
  ["4"]={"101","101","111","001","001"}, ["5"]={"111","100","111","001","111"},
  ["6"]={"111","100","111","101","111"}, ["7"]={"111","001","010","010","010"},
  ["8"]={"111","101","111","101","111"}, ["9"]={"111","101","111","001","111"},
  A={"010","101","111","101","101"}, B={"110","101","110","101","110"},
  C={"011","100","100","100","011"}, D={"110","101","101","101","110"},
  E={"111","100","110","100","111"}, F={"111","100","110","100","100"},
  G={"011","100","101","101","011"}, H={"101","101","111","101","101"},
  I={"111","010","010","010","111"}, J={"001","001","001","101","010"},
  K={"101","101","110","101","101"}, L={"100","100","100","100","111"},
  M={"101","111","111","101","101"}, N={"101","111","111","111","101"},
  O={"010","101","101","101","010"}, P={"110","101","110","100","100"},
  Q={"010","101","101","111","011"}, R={"110","101","110","101","101"},
  S={"011","100","010","001","110"}, T={"111","010","010","010","010"},
  U={"101","101","101","101","111"}, V={"101","101","101","101","010"},
  W={"101","101","111","111","101"}, X={"101","101","010","101","101"},
  Y={"101","101","010","010","010"}, Z={"111","001","010","100","111"},
  ["-"]={"000","000","111","000","000"}, ["+"]={"000","010","111","010","000"},
  [":"]={"0","1","0","1","0"}, [" "]={"0","0","0","0","0"},
}
local function colorDigit(c)
  local i=0
  while c>1 do c=c/2; i=i+1 end
  return hex:sub(i+1,i+1)
end
-- A subtle woven diamond pattern using ComputerCraft's 2x3 drawing pixels.
local function feltDot(x,y)
  local v=(x*73+y*131+x*y*17)%97
  local diagonalA=(x+2*y)%23
  local diagonalB=(x-2*y)%23
  if diagonalA==0 then return string.char(129) end
  if diagonalB==0 then return string.char(130) end
  if v==2 then return string.char(136) end
  return " "
end
local feltRows={}
local function drawFelt()
  local fg=string.rep(colorDigit(feltSpeckColor),W)
  local bg=string.rep(colorDigit(C.green),W)
  for y=3,H do
    if not feltRows[y] then
      local chars={}
      for x=1,W do chars[x]=feltDot(x,y) end
      feltRows[y]=table.concat(chars)
    end
    mon.setCursorPos(1,y)
    mon.blit(feltRows[y],fg,bg)
  end
end
-- Paint only visible felt. Keep wheel, bets, chip controls, titles and SPIN untouched.
local feltSpans
local finePixels={string.char(129),string.char(130),string.char(132),string.char(136),string.char(144)}
local function ambientSpace(x,y)
  if x<=1 or x>=W or y<=2 or y>H then return false end
  if x>=bx and x<=math.min(W,bx+boardW) and y>=boardY and y<=math.min(H,controlY+controlH-1) then return false end
  if x>=3 and x<=wheelW-2 and y>=wheelCY+wheelRY+1 then return false end
  local dx,dy=x-wheelCX,y-wheelCY
  if math.abs(dx)<=wheelRX and math.abs(dy)<=wheelRY then
    -- Leave a generous margin for moving wheel labels, the ball and highlights.
    if (dx/wheelRX)^2+(dy/wheelRY)^2<=1.44 then return false end
  end
  return true
end
local function buildFeltSpans()
  local spans={}
  for y=3,H do
    local x=2
    while x<W do
      while x<W and not ambientSpace(x,y) do x=x+1 end
      local first=x
      while x<W and ambientSpace(x,y) do x=x+1 end
      if first<x then spans[#spans+1]={x=first,y=y,width=x-first} end
    end
  end
  return spans
end
local function drawAmbientFelt()
  if not feltSpans then feltSpans=buildFeltSpans() end
  local base,green,gold,light=colorDigit(feltSpeckColor),colorDigit(C.green),colorDigit(C.orange),colorDigit(C.yellow)
  for _,span in ipairs(feltSpans) do
    local chars,fg={},{}
    local y=span.y
    for i=1,span.width do
      local x=span.x+i-1
      local wave=(2*x+3*y-2*backgroundFrame)%61
      local grain=(x*29+y*17+x*y*3)%97
      local glint=(x*37+y*43+backgroundFrame*11)%337
      local ch=feltRows[y]:sub(x,x)
      local color=base
      if glint==0 then
        ch=finePixels[(x+y+backgroundFrame)%#finePixels+1]; color=light
      elseif glint==1 then
        ch=finePixels[(x+y+backgroundFrame)%#finePixels+1]; color=gold
      elseif wave<7 and grain%3==0 then
        ch=finePixels[(x+2*y+math.floor(backgroundFrame/2))%#finePixels+1]
      end
      chars[i],fg[i]=ch,color
    end
    mon.setCursorPos(span.x,y)
    mon.blit(table.concat(chars),table.concat(fg),string.rep(green,span.width))
  end
  -- Subpixel golden glints sweep the existing side rails, restoring their studs.
  for y=3,H do
    local stud=y>=5 and (y-5)%6==0
    local rail=stud and light or gold
    local sparkle=not stud and (2*y-backgroundFrame)%23<2
    local ch=sparkle and finePixels[(y+backgroundFrame)%#finePixels+1] or " "
    for _,x in ipairs({1,W}) do
      local boardHere=x>=bx and x<=bx+boardW and y>=boardY and y<=controlY+controlH-1
      if not boardHere then mon.setCursorPos(x,y); mon.blit(ch,light,rail) end
    end
  end
end
local function advanceBackground()
  backgroundFrame=(backgroundFrame+1)%20226
  drawAmbientFelt()
end
-- Wenn Platz ist, Beschriftungen als gut lesbare Pixelbuchstaben zeichnen.
local function bigLabel(x,y,w,h,s,fg,bg,maxScale)
  s=tostring(s):upper()
  local rawWidth=0
  for i=1,#s do
    local f=font[s:sub(i,i)]
    if not f then return false end
    rawWidth=rawWidth+#f[1]+(i>1 and 1 or 0)
  end
  if rawWidth==0 then return false end
  local scale=math.min(math.floor(h/5),math.floor(w/rawWidth),maxScale or 3)
  if scale<1 then return false end
  local xx=x+math.floor((w-rawWidth*scale)/2)
  local yy=y+math.floor((h-5*scale)/2)
  for line=1,5 do
    local bits={}
    for i=1,#s do
      if i>1 then bits[#bits+1]=string.rep(colorDigit(bg),scale) end
      local pattern=font[s:sub(i,i)][line]
      for j=1,#pattern do
        bits[#bits+1]=string.rep(colorDigit(pattern:sub(j,j)=="1" and fg or bg),scale)
      end
    end
    local back=table.concat(bits)
    for repeatY=0,scale-1 do
      mon.setCursorPos(xx,yy+(line-1)*scale+repeatY)
      mon.blit(string.rep(" ",#back),string.rep(colorDigit(fg),#back),back)
    end
  end
  return true
end
-- ComputerCraft's 2x3 drawing characters allow a compact, matching 3x5 font.
local function microLabel(x,y,w,h,s,fg,bg)
  s=tostring(s):upper()
  local pixels={}
  local rawWidth=0
  for i=1,#s do
    local glyph=font[s:sub(i,i)]
    if not glyph then return false end
    if i>1 then rawWidth=rawWidth+1 end
    for row=1,5 do
      pixels[row]=pixels[row] or {}
      for col=1,#glyph[row] do pixels[row][rawWidth+col]=glyph[row]:sub(col,col)=="1" end
    end
    rawWidth=rawWidth+#glyph[1]
  end
  -- BLACK is the widest of RED, BLACK and ODD: use its width for all three.
  local scale=math.min(math.floor(w*2/19),math.floor(h*3/5),2)
  if scale<1 then return false end
  local cols=math.ceil(rawWidth*scale/2)
  local rows=math.ceil(5*scale/3)
  local xx=x+math.floor((w-cols)/2)
  local yy=y+math.floor((h-rows)/2)
  local function at(px,py)
    if px>rawWidth*scale or py>5*scale then return false end
    return pixels[math.floor((py-1)/scale)+1][math.floor((px-1)/scale)+1] or false
  end
  for row=1,rows do
    local chars,foreground,background={},{},{}
    for col=1,cols do
      local points={}
      for py=1,3 do for px=1,2 do
        points[#points+1]=at((col-1)*2+px,(row-1)*3+py)
      end end
      local mask=0
      for i=1,5 do if points[i] then mask=mask+2^(i-1) end end
      local inverted=points[6]
      chars[#chars+1]=string.char(128+(inverted and (31-mask) or mask))
      foreground[#foreground+1]=colorDigit(inverted and bg or fg)
      background[#background+1]=colorDigit(inverted and fg or bg)
    end
    mon.setCursorPos(xx,yy+row-1)
    mon.blit(table.concat(chars),table.concat(foreground),table.concat(background))
  end
  return true
end
local function button(x,y,w,h,s,bg,fg,action,data,compact)
  rect(x,y,w,h,bg)
  if compact or not bigLabel(x,y,w,h,s,fg,bg) then label(x,y+math.floor((h-1)/2),w,s,fg,bg) end
  if action then buttons[#buttons+1]={x=x,y=y,w=w,h=h,action=action,data=data} end
end
local function betControl(x,y,w,h,text,bg,fg,action,data,selected)
  local key=action..":"..tostring(data)
  local border=pressedKey==key and C.yellow or (selected and C.white or C.lightGray)
  rect(x,y,w,h,border)
  if w>2 and h>2 then
    rect(x+1,y+1,w-2,h-2,bg)
    local yy=y+math.floor((h-1)/2)
    if #text<=w-2 then label(x+1,yy,w-2,text,fg,bg)
    else label(x,yy,w,text,fg,bg) end
  else
    label(x,y+math.floor((h-1)/2),w,text,fg,bg)
  end
  buttons[#buttons+1]={x=x,y=y,w=w,h=h,action=action,data=data}
end
local function angle(y,x)
  if x>0 then return math.atan(y/x) end
  if x<0 and y>=0 then return math.atan(y/x)+math.pi end
  if x<0 then return math.atan(y/x)-math.pi end
  return y>=0 and math.pi/2 or -math.pi/2
end
local function digit(c)
  return colorDigit(c)
end
local function drawWheel(rot,ball,radius)
  local px,py
  if ball then
    px=math.floor(math.cos(ball)*wheelRX*radius+0.5)
    py=math.floor(math.sin(ball)*wheelRY*radius+0.5)
  end
  local function isBall(dx,dy)
    if not px then return false end
    local ox,oy=math.abs(px-dx),math.abs(py-dy)
    return (oy==0 and ox<=2) or (oy==1 and ox<=1)
  end
  local spokes={}
  for i=0,3 do
    local a=rot+i*math.pi/2
    spokes[math.floor(math.sin(a)*wheelRY*0.39+0.5)..":"..math.floor(math.cos(a)*wheelRX*0.39+0.5)]=true
  end
  -- Labels follow the actual European sequence and rotate together with the wheel.
  -- Tightly packed labels are omitted rather than overlapping on small monitors.
  local labels,occupied={},{}
  local order={}
  if result~=nil and ball and screen~="spinning" then
    for i,n in ipairs(wheel) do if n==result then order[#order+1]=i; break end end
  end
  for i=1,#wheel do if i~=order[1] then order[#order+1]=i end end
  for _,i in ipairs(order) do
    local n=wheel[i]
    local text=tostring(n)
    local a=rot+(i-1)*TWO_PI/37
    local radii=(result==n and ball and screen~="spinning") and {0.62,0.84,0.75,0.48,0.97,0.35} or {0.75,0.84}
    for _,r in ipairs(radii) do
      local dx=math.floor(math.cos(a)*wheelRX*r-(#text-1)/2+0.5)
      local dy=math.floor(math.sin(a)*wheelRY*r+0.5)
      local available=true
      for j=0,#text-1 do
        local key=dy..":"..(dx+j)
        if math.abs(dx+j)>wheelRX or math.abs(dy)>wheelRY or occupied[key] or isBall(dx+j,dy) then available=false end
      end
      if available then
        for j=1,#text do
          local key=dy..":"..(dx+j-1)
          labels[key]={text:sub(j,j),numberColor(n)}; occupied[key]=true
        end
        break
      end
    end
  end
  for dy=-wheelRY,wheelRY do
    local chars,fgs,bgs={},{},{}
    for dx=-wheelRX,wheelRX do
      local r=math.sqrt((dx/wheelRX)^2+(dy/wheelRY)^2)
      local bg,ch,fg=C.green," ",C.white
      if r<=1 then
        if r>0.90 then bg=C.brown
        elseif r>0.62 then
          local a=(angle(dy/wheelRY,dx/wheelRX)-rot)%TWO_PI
          bg=numberColor(wheel[math.floor(a/TWO_PI*37+0.5)%37+1])
        elseif r>0.48 then bg=C.orange
        elseif r>0.18 then bg=C.brown
        else bg=C.yellow end
      else
        ch=feltDot(wheelCX+dx,wheelCY+dy)
        fg=feltSpeckColor
      end
      if spokes[dy..":"..dx] then bg,ch,fg=C.brown,"+",C.yellow end
      local slot=labels[dy..":"..dx]
      if slot then bg,ch,fg=slot[2],slot[1],C.white end
      -- A bright 5x3 oval is easy to see while it travels around the wheel.
      if isBall(dx,dy) then
        bg,fg=C.white,C.black
        ch=" "
        if py==dy then
          local mark=(result~=nil and screen~="spinning") and tostring(result) or "o"
          local start=px-math.floor((#mark-1)/2)
          if dx>=start and dx<start+#mark then ch=mark:sub(dx-start+1,dx-start+1) end
        end
      end
      chars[#chars+1],fgs[#fgs+1],bgs[#bgs+1]=ch,digit(fg),digit(bg)
    end
    mon.setCursorPos(wheelCX-wheelRX,wheelCY+dy)
    mon.blit(table.concat(chars),table.concat(fgs),table.concat(bgs))
  end
  if result~=nil and ball and screen~="spinning" then
    local text=tostring(result)
    label(wheelCX-2,wheelCY,5,text,C.black,C.yellow)
  end
end
-- CASINO_IDLE_WHEEL_V1: decoration follows the wheel without changing the result.
local function animateIdleWheel()
  if screen=="spinning" then return end
  local step=0.08
  rotation=(rotation+step)%TWO_PI
  ballAngle=(ballAngle+step)%TWO_PI
  drawWheel(rotation,ballAngle,0.73)
end
local function header(s)
  rect(1,1,W,2,C.black)
  label(1,1,W,"R O U L E T T E   |   EUROPEAN   |   0 - 36",C.yellow,C.black)
  label(1,2,W,s,C.white,C.black)
end
local function chipsFor(kind,value)
  local chips={}
  local function collect(list)
    for _,b in ipairs(list) do
      if b.kind==kind and b.value==value then chips[#chips+1]=b end
    end
  end
  for _,p in ipairs(players) do collect(p.bets) end
  collect(bets)
  return chips
end
local function field(x,y,w,h,text,bg,fg,bet,active)
  local chips=chipsFor(bet.kind,bet.value)
  -- Black grid lines frame the number pockets and outside bets.
  rect(x,y,w,h,C.black)
  -- Shared one-character grid lines keep the layout crisp without thick gaps.
  local ix,iy,iw,ih=x+1,y+1,w-1,h-1
  local pocket=(bet.kind=="number" and bet.value~=0) or bet.kind=="red" or bet.kind=="black"
  local fill=pocket and bg or C.green
  local numberScale=math.min(math.floor((rowH-1)/5),math.floor((cellW-1)/7),3)
  if iw>0 and ih>0 then
    rect(ix,iy,iw,ih,fill)
    -- All numbered pockets use the same font size, including single digits.
    if bet.kind=="dozen" and iw>=12 and ih>=7 then
      label(ix,iy,iw,"DOZEN",C.yellow,fill)
      if not bigLabel(ix,iy+1,iw,ih-2,text,C.white,fill,2) then
        label(ix,iy+math.floor(ih/2),iw,text,C.white,fill)
      end
      label(ix,iy+ih-1,iw,"PAYS 2:1",C.yellow,fill)
    elseif bet.kind=="red" or bet.kind=="black" or bet.kind=="odd" or bet.kind=="even" or bet.kind=="low" or bet.kind=="high" then
      if ih>=5 and iw>=5 then label(ix,iy,iw,"- -",C.yellow,fill) end
      if (bet.kind=="red" or bet.kind=="black" or bet.kind=="odd") and microLabel(ix,iy,iw,ih,text,C.white,fill) then
        -- The three labels use the same compact font and size.
      else
        label(ix,iy+math.floor((ih-1)/2),iw,text,C.white,fill)
      end
    elseif bet.kind=="number" and numberScale<1 then
      label(ix,iy+math.floor((ih-1)/2),iw,text,C.white,fill)
    elseif #text>iw then
      label(x,y+math.floor((h-1)/2),w,text,C.white,fill)
    elseif not bigLabel(ix,iy,iw,ih,text,C.white,fill,bet.kind=="number" and numberScale or nil) then
      label(ix,iy+math.floor((ih-1)/2),iw,text,C.white,fill)
    end
  else
    rect(x,y,w,h,bg)
    label(x,y+math.floor((h-1)/2),w,text,fg,bg)
  end
  if bet.kind~="number" and w>3 and h>2 then
    mon.setCursorPos(x,y); mon.setBackgroundColor(C.black); mon.setTextColor(C.orange); mon.write("+")
  end
  if active then buttons[#buttons+1]={x=x,y=y,w=w,h=h,action="bet",data=bet} end
  if #chips>0 and iw>0 and ih>0 then
    -- Place the stack inside the field, just below the main label where possible.
    local offset=math.floor((ih-1)*0.7)
    local textTop,textBottom
    if bet.kind=="number" then
      if numberScale>0 then
        textTop=math.floor((ih-5*numberScale)/2)
        textBottom=textTop+5*numberScale-1
      else
        textTop=math.floor((ih-1)/2); textBottom=textTop
      end
    elseif bet.kind=="dozen" and iw>=12 and ih>=7 then
      local rawWidth=21 -- 1ST 12, 2ND 12 and 3RD 12 share the same width
      local scale=math.min(math.floor((ih-2)/5),math.floor(iw/rawWidth),2)
      if scale>0 then
        textTop=1+math.floor((ih-2-5*scale)/2); textBottom=textTop+5*scale-1
      else
        textTop=math.floor(ih/2); textBottom=textTop
      end
    elseif (bet.kind=="red" or bet.kind=="black" or bet.kind=="odd") and math.floor(iw*2/19)>=1 and math.floor(ih*3/5)>=1 then
      local scale=math.min(math.floor(iw*2/19),math.floor(ih*3/5),2)
      local rows=math.ceil(5*scale/3)
      textTop=math.floor((ih-rows)/2); textBottom=textTop+rows-1
    else
      textTop=math.floor((ih-1)/2); textBottom=textTop
    end
    if offset>=textTop and offset<=textBottom then
      if textBottom+1<ih then offset=textBottom+1
      elseif textTop>0 then offset=textTop-1 end
    end
    local chipY=iy+offset
    local slots=iw
    local countText=""
    if #chips>1 then
      countText="x"..#chips
      if #countText>slots-1 then countText="+" end
    end
    local shown=math.max(1,math.min(#chips,slots-#countText))
    local first=#chips-shown+1
    if #chips==1 and slots>=3 then
      local start=ix+math.floor((iw-3)/2)
      local chipBg,chipFg=unpack(chipColors[chips[1].color or 1])
      mon.setCursorPos(start,chipY); mon.setBackgroundColor(C.lightGray); mon.write(" ")
      mon.setCursorPos(start+1,chipY); mon.setBackgroundColor(chipBg); mon.setTextColor(chipFg); mon.write("o")
      mon.setCursorPos(start+2,chipY); mon.setBackgroundColor(C.lightGray); mon.write(" ")
    else
      local start=ix+math.floor((iw-shown-#countText)/2)
      for i=first,#chips do
        local chipBg,chipFg=unpack(chipColors[chips[i].color or 1])
        mon.setCursorPos(start+i-first,chipY)
        mon.setBackgroundColor(chipBg); mon.setTextColor(chipFg); mon.write("o")
      end
      if countText~="" then
        mon.setCursorPos(start+shown,chipY)
        mon.setBackgroundColor(fill); mon.setTextColor(C.yellow); mon.write(countText)
      end
    end
  end
end
local function drawBoard()
  local active=screen=="betting"
  local x,y=bx,boardY
  field(x,y,zeroW,rowH*3,"0",C.green,C.white,{kind="number",value=0,label="0"},active)
  for row=1,3 do
    for col=1,12 do
      local n=(col-1)*3+(4-row)
      field(x+zeroW+(col-1)*cellW,y+(row-1)*rowH,cellW,rowH,tostring(n),numberColor(n),C.white,
        {kind="number",value=n,label=tostring(n)},active)
    end
    local n=4-row
    field(x+zeroW+12*cellW,y+(row-1)*rowH,columnW,rowH,"2:1",C.gray,C.white,
      {kind="column",value=n,label="Column "..n},active)
  end
  for d=1,3 do
    field(x+zeroW+(d-1)*4*cellW,dozenY,4*cellW,rowH,({"1ST 12","2ND 12","3RD 12"})[d],C.gray,C.white,
      {kind="dozen",value=d,label="Dozen "..d},active)
  end
  local outside={{"1 TO 18","low",C.gray},{"EVEN","even",C.gray},{"RED","red",C.red},
    {"BLACK","black",C.black},{"ODD","odd",C.gray},{"19 TO 36","high",C.gray}}
  for i,v in ipairs(outside) do
    field(x+zeroW+(i-1)*2*cellW,dozenY+rowH,2*cellW,rowH,v[1],v[3],C.white,
      {kind=v[2],label=v[1]},active)
  end
  -- The two marked rails continue the edges of the number-grid downwards.
  rect(x,dozenY,1,infoY-dozenY+1,C.black)
  rect(x+zeroW+12*cellW,dozenY,1,infoY-dozenY+1,C.black)
  if x+boardW<=W then rect(x+boardW,y,1,infoY-y,C.black) end
  rect(x,infoY,boardW,1,C.black)
  local balance=current and ((current.estimated and "~" or "")..tostring(current.balance)) or "-"
  local cap=mode and MODES[mode].limit
  label(x,infoY,boardW,"BALANCE: "..balance.." | CHIP: "..chip.." | BET: "..total..(cap and ("/"..cap) or ""),C.yellow,C.black)
  if screen=="betting" then
    local chipH=math.max(1,math.floor(controlH/2))
    local adjustH=controlH-chipH
    local chipW=math.floor(boardW/5)
    local values=MODES[mode].chips
    for i,value in ipairs(values) do
      local start=x+(i-1)*chipW
      local width=i==#values and (boardW-4*chipW) or (chipW-1)
      local bg,fg=unpack(chipColors[i])
      local text=(MODES[mode].additive and "+" or "")..tostring(value)
      betControl(start,controlY,width,chipH,text,bg,fg,"chip_preset",i,selectedChip==i)
    end
    local controls={
      {"CLR "..MODES[mode].initial,C.brown,C.white,"chip_reset"}, {"UNDO",C.orange,C.black,"undo"},
      {"CONFIRM",C.lime,C.black,"submit"},
    }
    local n=math.floor(boardW/#controls)
    for i,c in ipairs(controls) do
      local start=x+(i-1)*n
      local width=i==#controls and (boardW-(#controls-1)*n) or (n-1)
      betControl(start,controlY+chipH,width,adjustH,c[1],c[2],c[3],c[4],c[5])
    end
  end
end
local function nextSession()
  for _,s in ipairs(sessions) do if not s.roundBet and not locked(s.account,mode) then return s end end
  return nil
end
local function enoughPlayers()
  if mode=="single" then return true end
  local count=0
  for _,s in ipairs(sessions) do
    if s.roundBet or not locked(s.account,mode) then count=count+1 end
  end
  return count>=2
end
local function readyToSpin()
  return #players>=(mode=="single" and 1 or 2) and not nextSession()
end
local spinGlyphs={
  {"01111","10000","10000","01110","00001","00001","11110"},
  {"11110","10001","10001","11110","10000","10000","10000"},
  {"11111","00100","00100","00100","00100","00100","11111"},
  {"10001","11001","10101","10101","10011","10001","10001"},
}
local function drawSpinTitle(x,y,w,h)
  local scale=math.min(math.floor(w/23),math.floor(h/7),2)
  if scale<1 then
    if not microLabel(x,y,w,h,"SPIN",C.white,C.red) then
      label(x,y+math.floor((h-1)/2),w,"SPIN",C.white,C.red)
    end
    return
  end
  local startX=x+math.floor((w-23*scale)/2)
  local startY=y+math.floor((h-7*scale)/2)
  for row=1,7 do
    local pixels={}
    for i,glyph in ipairs(spinGlyphs) do
      if i>1 then pixels[#pixels+1]=string.rep(colorDigit(C.red),scale) end
      for col=1,5 do
        local color=glyph[row]:sub(col,col)=="1" and C.white or C.red
        pixels[#pixels+1]=string.rep(colorDigit(color),scale)
      end
    end
    local background=table.concat(pixels)
    for dy=0,scale-1 do
      mon.setCursorPos(startX,startY+(row-1)*scale+dy)
      mon.blit(string.rep(" ",#background),string.rep(colorDigit(C.white),#background),background)
    end
  end
end
local function drawSpinButton(x,y,w,h)
  if w>=14 and h>=7 then
    -- Dark wood, brass, a dark keyline and a red enamel centre.
    rect(x,y,w,h,C.brown)
    rect(x+1,y+1,w-2,h-2,C.orange)
    rect(x+2,y+2,w-4,h-4,C.black)
    rect(x+3,y+3,w-6,h-6,C.red)
    drawSpinTitle(x+3,y+3,w-6,h-6)
    rect(x+1,y+1,1,1,C.yellow); rect(x+w-2,y+1,1,1,C.yellow)
    rect(x+1,y+h-2,1,1,C.yellow); rect(x+w-2,y+h-2,1,1,C.yellow)
  elseif w>2 and h>2 then
    -- Compact displays retain a clear brass edge and a centred label.
    rect(x,y,w,h,C.orange)
    rect(x+1,y+1,w-2,h-2,C.red)
    drawSpinTitle(x+1,y+1,w-2,h-2)
  else
    button(x,y,w,h,"SPIN",C.red,C.white)
  end
  buttons[#buttons+1]={x=x,y=y,w=w,h=h,action="spin"}
end
local function drawTable()
  buttons={}
  mon.setBackgroundColor(C.green); mon.clear()
  drawFelt()
  -- A slim brass rail frames the darker felt without covering touch targets.
  rect(1,3,1,H-2,C.orange)
  rect(W,3,1,H-2,C.orange)
  for y=5,H,6 do
    rect(1,y,1,1,C.yellow)
    rect(W,y,1,1,C.yellow)
  end
  local title=mode and MODES[mode].title or "WELCOME"
  local sub=screen=="betting" and ("Account "..(current and current.account or "-")) or (#sessions.." players signed in")
  header(title.." | "..sub.." | Bank "..CONFIG.bankServer)
  drawWheel(rotation,ballAngle,0.73)
  if screen=="lobby" and readyToSpin() then
    local y=wheelCY+wheelRY+1
    drawSpinButton(3,y,wheelW-4,H-y+1)
  end
  drawBoard()
  drawAmbientFelt()
end
local function uRect(x,y,w,h,bg)
  control.setBackgroundColor(bg)
  for yy=y,y+h-1 do control.setCursorPos(x,yy); control.write(string.rep(" ",w)) end
end
local function uLabel(x,y,w,text,fg,bg)
  text=tostring(text):sub(1,w)
  control.setBackgroundColor(bg); control.setTextColor(fg)
  control.setCursorPos(x+math.floor((w-#text)/2),y); control.write(text)
end
local function uButton(x,y,w,h,text,bg,fg,action,data)
  uRect(x,y,w,h,bg); uLabel(x,y+math.floor((h-1)/2),w,text,fg,bg)
  if action then uiButtons[#uiButtons+1]={x=x,y=y,w=w,h=h,action=action,data=data} end
end
local function uActionButton(x,y,w,h,text,bg,fg,action)
  uRect(x,y,w,h,bg)
  if h>=2 then uRect(x,y+h-1,w,1,C.orange) end
  uLabel(x,y+math.floor((h-1)/2),w,text,fg,bg)
  uiButtons[#uiButtons+1]={x=x,y=y,w=w,h=h,action=action}
end
-- Gold trim, coloured enamel and a dark lower edge give the mode buttons depth.
local function uModeButton(x,y,w,h,title,shortTitle,subtitle,bg,modeName)
  local inner=w>=3 and w-2 or w
  if h<3 then
    uRect(x,y,w,h,bg)
    uLabel(x,y,w,#title<=w and title or shortTitle,C.white,bg)
    uRect(x,y+h-1,w,1,C.orange)
  else
    uRect(x,y,w,h,C.orange)
    uRect(x+1,y,w-2,1,C.yellow)
    uRect(x+1,y+1,w-2,h-2,bg)
    uRect(x+1,y+h-1,w-2,1,C.black)
    local showSubtitle=h>=6 and #subtitle<=inner
    local textY=y+math.floor((h-1)/2)-(showSubtitle and 1 or 0)
    local caption=#title<=inner and title or shortTitle
    if #caption>inner then caption=modeName=="single" and "1P" or "MP" end
    uLabel(x+1,textY,inner,caption,C.white,bg)
    if showSubtitle then uLabel(x+1,textY+1,inner,subtitle,C.yellow,bg) end
  end
  uiButtons[#uiButtons+1]={x=x,y=y,w=w,h=h,action="mode",data=modeName}
end
local function uRosterPages(y,pageCount)
  local third=math.floor(CW/3)
  uButton(1,y,third,1,"<",C.gray,C.white,rosterPage>1 and "roster_prev" or nil)
  uLabel(third+1,y,CW-2*third,rosterPage.."/"..pageCount,C.yellow,C.green)
  uButton(CW-third+1,y,third,1,">",C.gray,C.white,rosterPage<pageCount and "roster_next" or nil)
end
local helpParagraphs={
  "Welcome to European roulette! The wheel has numbers 0 to 36. Choose a game mode to begin.",
  "SINGLE: one player. Up to $15000 total per round. After 30 games: 30 minutes cooldown.",
  "MULTIPLAYER: 2 to 10 players. Up to $50000 per player per round. After 30 games: 15 minutes cooldown.",
  "HIGH ROLLER: 2 to 10 players. No fixed table limit. Up to 10 games in 24 hours, starting with your first game.",
  "SINGLE and MULTIPLAYER: unused games reset 1 hour after your first game if the limit has not been reached.",
  "Insert your bank card. It will be ejected after reading. Enter your five-digit PIN on this monitor.",
  "In MULTIPLAYER and HIGH ROLLER use ADD CARD for each player. Both modes need at least two players with confirmed bets.",
  "Players bet in login order on the large table. Your balance and selected chip are shown there.",
  "SINGLE chips: 100 yellow, 200 red, 500 green, 1000 blue, 2500 black. CLR resets the chip to 100.",
  "MULTIPLAYER chips: 100 yellow, 500 red, 1000 green, 2500 blue, 5000 black. CLR resets the chip to 100.",
  "HIGH ROLLER starts at 10000. Buttons ADD 2500 yellow, 5000 red, 10000 green, 25000 blue or 50000 black. CLR resets to 10000.",
  "Tap a field to place a chip. Tap more fields or repeat to stack chips. UNDO removes the last chip.",
  "Press CONFIRM to debit your bet. Once everyone has confirmed, press SPIN below the wheel.",
  "A single number pays 36 times your bet including stake. Dozens and columns pay 3 times. Red, black, odd, even and halves pay 2 times.",
  "Zero only wins on a direct bet on 0. Winning bets are paid to the bank account after the spin.",
  "After the result, each player chooses STAY or LEAVE. Previous chips are cleared for the next round.",
  "Open LIMITS for each card's remaining games or cooldown. RESULT HISTORY shows previous winning numbers.",
}
local function wrapHelp(width)
  local lines={}
  for _,paragraph in ipairs(helpParagraphs) do
    local line=""
    for word in paragraph:gmatch("%S+") do
      while #word>width do
        if line~="" then lines[#lines+1]=line; line="" end
        lines[#lines+1]=word:sub(1,width); word=word:sub(width+1)
      end
      if #line+#word+(line~="" and 1 or 0)>width then lines[#lines+1]=line; line="" end
      line=line=="" and word or (line.." "..word)
    end
    if line~="" then lines[#lines+1]=line end
    lines[#lines+1]=""
  end
  return lines
end
local function handleHelp(action)
  if action=="help" then screen="help"; helpOffset=1; status="Use UP and DOWN to read."
  elseif action=="help_up" then helpOffset=helpOffset-1
  elseif action=="help_down" then helpOffset=helpOffset+1
  elseif action=="help_close" then screen="menu"; status="Choose a game mode."
  else return false end
  return true
end
local function drawControl()
  uiButtons={}; control.setBackgroundColor(C.green); control.clear()
  uRect(1,1,CW,1,C.black); uLabel(1,1,CW,"ROULETTE - PLAYER CONTROL",C.yellow,C.black)
  local gap=CH>=18 and 1 or 0
  local actionH=CH>=15 and 2 or 1
  local footerH=CH>=14 and 2 or 1
  local footerY=CH-1-footerH
  if screen=="menu" then
    local prompt=namesWarning and "Could not read all card names." or (speaker and "SELECT GAME MODE" or "Connect a Speaker for sound")
    uLabel(1,2,CW,prompt,C.white,C.green)
    local w=math.floor((CW-5)/2)
    local menuGap=CH>=12 and 1 or 0
    local h=math.floor((footerY-4-menuGap)/2)
    uModeButton(2,4,w,h,"SINGLE","SOLO","SOLO TABLE",C.blue,"single")
    uModeButton(CW-w,4,w,h,"MULTIPLAYER","MULTI","PLAY TOGETHER",C.red,"multi")
    uModeButton(2,4+h+menuGap,CW-2,h,"HIGH ROLLER","HIGH ROLLER","PREMIUM TABLE",C.brown,"high")
  elseif screen=="waiting" then
    uLabel(1,math.floor(CH/2)-1,CW,"INSERT YOUR BANK CARD",C.yellow,C.green)
    uLabel(1,math.floor(CH/2)+1,CW,"The card will be ejected",C.white,C.green)
    uButton(2,CH-2-actionH,CW-2,actionH,"CANCEL",C.red,C.white,"cancel_card")
  elseif screen=="pin" then
    local padW=math.min(CW-2,27)
    local padX=math.floor((CW-padW)/2)+1
    local kw=math.floor(padW/3)
    local kh=math.max(1,math.min(2,math.floor((CH-4-4*gap)/5)))
    local blockH=5*kh+4*gap
    local y0=math.max(3,math.floor((CH-1-blockH)/2)+1)
    uLabel(padX,y0-1,padW,"PIN: "..string.rep("*",#input),C.yellow,C.green)
    for row=1,3 do for col=1,3 do
      local n=(row-1)*3+col
      uButton(padX+(col-1)*kw,y0+(row-1)*(kh+gap),kw-1,kh,tostring(n),C.gray,C.white,"digit",tostring(n))
    end end
    local y=y0+3*(kh+gap)
    uButton(padX,y,kw-1,kh,"DEL",C.orange,C.black,"backspace")
    uButton(padX+kw,y,kw-1,kh,"0",C.gray,C.white,"digit","0")
    uButton(padX+2*kw,y,kw-1,kh,"OK",C.lime,C.black,"confirm")
    uButton(padX,y+kh+gap,padW-1,kh,"CANCEL",C.red,C.white,"cancel")
  elseif screen=="lobby" or screen=="results" then
    local rosterY=CH<12 and 2 or 3
    local spinH=math.max(actionH,math.min(4,math.floor(CH/4)))
    local spinY=footerY-spinH
    local pageSize=math.max(1,math.min(4,math.floor((spinY-1-rosterY+gap)/(1+gap))))
    local rh=math.max(1,math.floor((spinY-rosterY-1-(pageSize-1)*gap)/pageSize))
    local pageCount=math.max(1,math.ceil(#sessions/pageSize))
    rosterPage=math.max(1,math.min(rosterPage,pageCount))
    local left=CW<25 and CW-8 or math.floor(CW*0.46)
    local middle=math.floor((CW-left)/2)
    local right=CW-left-middle
    local nextPlayer=nextSession()
    for row=1,pageSize do
      local i=(rosterPage-1)*pageSize+row
      local s=sessions[i]; if not s then break end
      local y=rosterY+(row-1)*(rh+gap)
      local bal=(s.estimated and "~" or "")..tostring(s.balance)
      uRect(1,y,left,rh,C.black)
      if screen=="results" then
        local payout=tostring(s.lastPayout or 0)
        local score=CW<25 and (i.."+"..payout) or ("P"..i.." PAY "..payout)
        uLabel(1,y,left,score,C.yellow,C.black)
        if rh>=2 then uLabel(1,y+rh-1,left,"BAL $"..bal,C.white,C.black) end
      else
        uLabel(1,y,left,"P"..i.." "..limitText(s.account,mode),C.yellow,C.black)
        if rh>=2 then uLabel(1,y+rh-1,left,"ID "..s.account.." $"..bal,C.white,C.black) end
      end
      if screen=="results" then
        uButton(left+1,y,middle,rh,s.decided and "STAYING" or "STAY",C.lime,C.black,not s.decided and "stay" or nil,s)
        uButton(left+middle+1,y,right,rh,"LEAVE",C.red,C.white,"leave",s)
      else
        local selectable=s==nextPlayer and enoughPlayers()
        local waiting=middle>=7 and "WAITING" or "WAIT"
        local title=s.roundBet and "READY" or (locked(s.account,mode) and "LOCK" or (selectable and "PLAY" or waiting))
        uButton(left+1,y,middle,rh,title,selectable and C.lime or C.gray,C.black,selectable and "select" or nil,s)
        uButton(left+middle+1,y,right,rh,"LEAVE",C.red,C.white,"leave",s)
      end
    end
    uRosterPages(spinY-1,pageCount)
    if screen=="lobby" then
      local canAdd=(mode=="multi" or mode=="high") and #sessions<CONFIG.maxPlayers
      local canSpin=readyToSpin()
      if canAdd and canSpin then
        local addW=math.floor(CW/2)
        uActionButton(1,spinY,addW,spinH,CW<25 and "ADD" or "ADD CARD",C.cyan,C.black,"join")
        uLabel(addW+1,spinY+math.floor((spinH-1)/2),CW-addW,CW<25 and "TABLE" or "SPIN ON TABLE",C.yellow,C.green)
      elseif canAdd then
        uActionButton(1,spinY,CW,spinH,CW<25 and "ADD" or "ADD CARD",C.cyan,C.black,"join")
      elseif canSpin then
        uLabel(1,spinY+math.floor((spinH-1)/2),CW,"SPIN ON TABLE",C.yellow,C.green)
      end
    end
  elseif screen=="help" then
    local lines=wrapHelp(CW-2)
    local pageSize=math.max(1,CH-6)
    local lastOffset=math.max(1,#lines-pageSize+1)
    helpOffset=math.max(1,math.min(helpOffset,lastOffset))
    uLabel(1,2,CW,"HOW TO PLAY "..helpOffset.."/"..lastOffset,C.yellow,C.green)
    for row=1,pageSize do
      local line=lines[helpOffset+row-1]; if not line then break end
      control.setBackgroundColor(C.green); control.setTextColor(C.white)
      control.setCursorPos(2,row+2); control.write(line)
    end
    local half=math.floor(CW/2)
    uButton(1,CH-3,half,1,"UP",C.gray,C.white,helpOffset>1 and "help_up" or nil)
    uButton(half+1,CH-3,CW-half,1,"DOWN",C.blue,C.white,helpOffset<lastOffset and "help_down" or nil)
    uButton(1,CH-1,CW,1,"BACK",C.orange,C.black,"help_close")
  elseif screen=="limits" then
    local ids={}; for id in pairs(knownIds) do ids[#ids+1]=id end; table.sort(ids)
    local pageSize=math.max(1,math.floor((CH-6)/4))
    local pageCount=math.max(1,math.ceil(#ids/pageSize))
    limitsPage=math.max(1,math.min(limitsPage,pageCount))
    uLabel(1,2,CW,"LIMITS "..limitsPage.."/"..pageCount,C.yellow,C.green)
    if #ids==0 then uLabel(1,3,CW,"NO CARDS YET",C.white,C.green) end
    for row=1,pageSize do
      local id=ids[(limitsPage-1)*pageSize+row]; if not id then break end
      local y=3+(row-1)*4
      local name=cardNames[id]
      uLabel(1,y,CW,name and (name.." #"..id) or ("CARD "..id),C.yellow,C.black)
      uLabel(1,y+1,CW,"SINGLE "..limitText(id,"single"),C.white,C.green)
      uLabel(1,y+2,CW,"MULTI "..limitText(id,"multi"),C.white,C.green)
      uLabel(1,y+3,CW,"HIGH "..limitText(id,"high"),C.white,C.green)
    end
    local half=math.floor(CW/2)
    uButton(1,CH-3,half,1,"PREV",C.gray,C.white,limitsPage>1 and "limits_prev" or nil)
    uButton(half+1,CH-3,CW-half,1,"NEXT",C.gray,C.white,limitsPage<pageCount and "limits_next" or nil)
    uButton(1,CH-1,CW,1,"BACK",C.orange,C.black,"limits_close")
  elseif screen=="history" then
    local pageSize=math.max(1,CH-6)
    local pageCount=math.max(1,math.ceil(#history/pageSize))
    historyPage=math.max(1,math.min(historyPage,pageCount))
    uLabel(1,2,CW,"RESULTS "..historyPage.."/"..pageCount,C.yellow,C.green)
    local first=#history-(historyPage-1)*pageSize
    if first==0 then uLabel(1,3,CW,"NO RESULTS YET",C.white,C.green) end
    for row=1,pageSize do
      local index=first-row+1
      if index<1 then break end
      local n=history[index]
      local col=n==0 and "GREEN" or (red[n] and "RED" or "BLACK")
      uRect(1,row+2,CW,1,numberColor(n))
      uLabel(1,row+2,CW,"#"..index.."  "..n.." "..col,C.white,numberColor(n))
    end
    local half=math.floor(CW/2)
    uButton(1,CH-3,half,1,"NEWER",C.gray,C.white,historyPage>1 and "history_newer" or nil)
    uButton(half+1,CH-3,CW-half,1,"OLDER",C.gray,C.white,historyPage<pageCount and "history_older" or nil)
    uButton(1,CH-1,CW,1,"BACK",C.orange,C.black,"history_close")
  elseif screen=="betting" then
    uLabel(1,2,CW,"TURN: "..(current and current.account or "-"),C.yellow,C.green)
    local backY=footerY-actionH
    local pageSize=math.max(1,backY-4)
    local pageCount=math.max(1,math.ceil(#sessions/pageSize))
    rosterPage=math.max(1,math.min(rosterPage,pageCount))
    for row=1,pageSize do
      local i=(rosterPage-1)*pageSize+row
      local s=sessions[i]; if not s then break end
      uLabel(1,2+row,CW,"P"..i.." ID"..s.account.." "..limitText(s.account,mode),C.white,C.green)
    end
    uRosterPages(backY-1,pageCount)
    uButton(2,backY,CW-2,actionH,CW<25 and "BACK" or "BACK TO PLAYERS",C.gray,C.white,"lobby")
  else
    uLabel(1,math.floor(CH/2),CW,screen=="spinning" and "WHEEL SPINNING" or "GAME PAUSED",C.yellow,C.green)
  end
  if screen=="menu" then
    uActionButton(1,footerY,CW,footerH,"HOW TO PLAY",C.blue,C.white,"help")
    local half=math.floor(CW/2)
    uActionButton(1,CH-1,half,2,CW<25 and "HISTORY" or "RESULT HISTORY",C.blue,C.white,"history")
    uActionButton(half+1,CH-1,CW-half,2,"LIMITS",C.brown,C.white,"limits")
  elseif screen=="lobby" or screen=="results" or screen=="betting" then
    local half=math.floor(CW/2)
    uActionButton(1,footerY,half,footerH,CW<25 and "HISTORY" or "RESULT HISTORY",C.blue,C.white,"history")
    uActionButton(half+1,footerY,CW-half,footerH,"LIMITS",C.brown,C.white,"limits")
    local last=history[#history]
    local col=last and (last==0 and "GREEN" or (red[last] and "RED" or "BLACK")) or ""
    uLabel(1,CH-1,CW,last and ("LAST: "..last.." "..col) or "NO RESULTS YET",C.yellow,C.green)
  end
  if screen~="menu" then uRect(1,CH,CW,1,C.black); uLabel(1,CH,CW,status,C.white,C.black) end
end
local function draw()
  drawTable()
  drawControl()
  if clockTimer and os.cancelTimer then os.cancelTimer(clockTimer) end
  clockTimer=os.startTimer(backgroundInterval)
end

-- Anhaengen statt Ueberschreiben: fruehere Transaktionsstaende bleiben erhalten.
local function journal(phase)
  local f=assert(fs.open(CONFIG.journal,"a"),"Could not write transaction journal")
  f.writeLine("--- "..phase.." ---")
  if result~=nil then f.writeLine("Result: "..result) end
  for i,p in ipairs(players) do
    f.writeLine("Player "..i.."; Account "..p.account.."; Bet "..p.total.."; Status "..p.stage.."; Payout "..(p.payout or "pending"))
    local totals,order={},{}
    for _,b in ipairs(p.bets) do
      local key=b.kind..":"..tostring(b.value)
      if not totals[key] then totals[key]={label=b.label,amount=0}; order[#order+1]=key end
      totals[key].amount=totals[key].amount+b.amount
    end
    for _,key in ipairs(order) do f.writeLine("  "..totals[key].label..": "..totals[key].amount) end
  end
  f.close()
end
local function clearJournal() if fs.exists(CONFIG.journal) then fs.delete(CONFIG.journal) end end
local function loadHistory()
  if not fs.exists(CONFIG.history) then return end
  local ok=pcall(function()
    local file=assert(fs.open(CONFIG.history,"r"))
    while true do
      local line=file.readLine()
      if not line then break end
      local n=tonumber(line)
      if n and n>=0 and n<=36 and n==math.floor(n) then history[#history+1]=n end
    end
    file.close()
  end)
  if not ok then historyWriteFailed=true; status="Could not read result history." end
end
local function recordResult(n)
  history[#history+1]=n
  local ok=pcall(function()
    local file=assert(fs.open(CONFIG.history,"a"))
    file.writeLine(tostring(n)); file.close()
  end)
  if not ok then historyWriteFailed=true end
end
local function halt(message)
  status=message.." - CHECK JOURNAL"
  screen="blocked"; draw()
  error(message..". Check the bank and "..CONFIG.journal.." manually; see README.md.",0)
end
local function bank(command,acct,amount,pin)
  local msg=command=="bal" and {"bal",acct,CONFIG.atm,pin} or {command,acct,amount,CONFIG.atm,pin}
  rednet.send(CONFIG.bankServer,msg,"banking")
  local deadline=os.clock()+CONFIG.bankTimeout
  while true do
    local remaining=deadline-os.clock()
    if remaining<=0 then return nil,"Timeout" end
    local sender,res=rednet.receive("banking",remaining)
    if not sender then return nil,"Timeout" end
    if sender==CONFIG.bankServer and type(res)=="table" and res[1]==command.."R" then
      if res[2]==true then return true,res[3] end
      if res[2]==false then return false,res[3] end
      return nil,"Unexpected bank response"
    end
  end
end
local function beginPlayer(player)
  if not enoughPlayers() then screen="lobby"; status=MODES[mode].title.." needs at least 2 players."; return end
  if locked(player.account,mode) then screen="lobby"; status="Cooldown: "..limitText(player.account,mode); return end
  current=player; bets={}; total=0; chip=MODES[mode].initial; selectedChip=1
  rosterPage=1
  pressedKey=nil; pressedTimer=nil; screen="betting"
  local ok,res=bank("bal",player.account,nil,player.pin)
  if ok==true and tonumber(res) then
    player.balance=tonumber(res); player.estimated=false
    status="Your turn: choose a chip and place bets."
  else
    player.estimated=true; status="Balance could not be refreshed."
  end
end
local function login(pin)
  if #sessions>=CONFIG.maxPlayers then
    account=nil; cardName=nil; cardNameRead=false; screen="lobby"; status="Table full ("..CONFIG.maxPlayers.." players)."; return
  end
  status="Checking account with bank..."; draw()
  local ok,res=bank("bal",account,nil,pin)
  if ok~=true or not tonumber(res) then
    account=nil; cardName=nil; cardNameRead=false; screen="waiting"; status="Login failed: "..tostring(res)..". Insert card again."; return
  end
  if not knownIds[account] then
    local saved,err=saveLimit(account,"single",0,0)
    if not saved then error("Cannot save card ID to "..CONFIG.limits..": "..tostring(err),0) end
  end
  lbNames[account]=cardName
  lb.balance(account,cardName,tonumber(res))
  local nameSaved=not cardNameRead or saveCardName(account,cardName)
  cardName=nil; cardNameRead=false
  local session={account=account,pin=pin,balance=tonumber(res),estimated=false,roundBet=false}
  sessions[#sessions+1]=session
  current=nil; account=nil; bets={}; total=0; screen="lobby"; status="Signed in. Players bet in login order."
  if locked(session.account,mode) then status="Cooldown: "..limitText(session.account,mode)..". Other modes available."
  elseif not enoughPlayers() then status=MODES[mode].title.." needs at least 2 players. Add a card."
  elseif #players>0 and nextSession()==session then beginPlayer(session) end
  if not nameSaved then status="Could not save card name." end
end
local function submitPlayer()
  if not current then screen="lobby"; status="Please sign in first."; return end
  if not enoughPlayers() then screen="lobby"; status=MODES[mode].title.." needs at least 2 players."; return end
  if locked(current.account,mode) then screen="lobby"; status="Cooldown: "..limitText(current.account,mode); return end
  if MODES[mode].limit and total>MODES[mode].limit then status="Round limit exceeded."; return end
  status="Checking balance..."; draw()
  local ok,res=bank("bal",current.account,nil,current.pin)
  if ok~=true or not tonumber(res) then screen="betting"; status="Balance unavailable: "..tostring(res); return end
  current.balance=tonumber(res); current.estimated=false
  if current.balance<total then screen="betting"; status="Insufficient balance"; return end
  local p={account=current.account,pin=current.pin,bets=bets,total=total,stage="WITHDRAWAL_UNCERTAIN",session=current}
  players[#players+1]=p
  journal("WITHDRAWAL PREPARED OR SENT")
  ok,res=bank("wit",current.account,total,current.pin)
  if ok==nil then halt("Withdrawal not confirmed") end
  if not ok then
    p.stage="REJECTED"; journal("WITHDRAWAL REJECTED")
    table.remove(players)
    if #players==0 then clearJournal() end
    screen="betting"; status="Bet rejected: "..tostring(res); return
  end
  p.stage="WITHDRAWN"; journal("WITHDRAWAL CONFIRMED")
  current.balance=current.balance-total; current.roundBet=true
  current=nil; bets={}; total=0
  local nextPlayer=nextSession()
  if nextPlayer then beginPlayer(nextPlayer)
  else screen="lobby"; status="All bets accepted. Press SPIN." end
end
local function spin()
  if mode~="single" and #players<2 then status=MODES[mode].title.." needs 2 confirmed players."; return end
  if #players==0 or nextSession() then status="Each signed-in player must bet or leave first."; return end
  local index=math.random(1,37)
  result=wheel[index]
  for _,p in ipairs(players) do
    p.payout=0
    for _,bet in ipairs(p.bets) do local yes,mult=wins(bet,result); if yes then p.payout=p.payout+bet.amount*mult end end
    p.stage="RESULT_SET"
  end
  journal("RESULT SET; PAYOUTS NOT YET SENT")
  -- Record a game before showing the spin or paying out; the transaction journal
  -- blocks restart if any record fails or the computer stops mid-round.
  for _,p in ipairs(players) do
    local count,untilTime=limitState(p.account,mode)
    local expires
    count,expires=lb.limitAdvance(count,untilTime,MODES[mode].games,mode=='high' and 86400000 or 3600000,MODES[mode].cooldown*1000,mode=='high',now())
    if not count then halt("Player is on cooldown") end
    local ok,err=saveLimit(p.account,mode,count,expires)
    if not ok then halt("Could not save game limit: "..tostring(err)) end
  end
  screen="spinning"; status="No more bets!"; draw(); sound("bass",0.8,5)
  local spinRotation,spinBall=rotation,ballAngle
  for frame=1,90 do
    local t=frame/90
    rotation=spinRotation+frame*0.16
    local a=spinBall-frame*(0.6-0.35*t)
    if frame>72 then
      local target=rotation+(index-1)*TWO_PI/37
      a=a+((target-a+math.pi)%TWO_PI-math.pi)*(frame-72)/18
    end
    drawWheel(rotation,a,0.83-0.10*t)
    if frame%4==0 then advanceBackground() end
    local beat=t<0.7 and 3 or 5
    if frame%beat==0 then
      sound("hat",0.5,math.floor(12+6*t))
      ballSound(math.floor(12+6*t),1.6-0.45*t)
    end
    sleep(0.05+0.09*t*t)
  end
  ballAngle=rotation+(index-1)*TWO_PI/37
  for i,p in ipairs(players) do
    if p.payout>0 then
      p.stage="PAYOUT_UNCERTAIN"; journal("PAYOUT PREPARED OR SENT")
      status="Paying player "..i.." ..."; draw()
      local ok,res=bank("dep",p.account,p.payout,p.pin)
      if ok~=true then halt("Payout for player "..i.." not confirmed: "..tostring(res)) end
      p.stage="PAID"; journal("PAYOUT CONFIRMED")
      p.session.balance=p.session.balance+p.payout
    else
      p.stage="LOST"; journal("PLAYER LOST")
    end
    p.pin=nil
  end
  clearJournal()
  recordResult(result)
  for _,s in ipairs(sessions) do
    s.lastPayout=0
    for _,p in ipairs(players) do if p.session==s then s.lastPayout=p.payout end end
    s.roundBet=false; s.decided=false
    local ok,res=bank("bal",s.account,nil,s.pin)
    if ok==true and tonumber(res) then s.balance=tonumber(res); s.estimated=false
    else s.estimated=true end
    for _,p in ipairs(players) do
      if p.session==s then lb.record("Roulette",p.account,lbNames[p.account] or cardNames[p.account],p.total,p.payout,not s.estimated and s.balance or nil) end
    end
  end
  rosterPage=1; screen="results"; status=historyWriteFailed and "History save failed; current results are in memory." or "Each player chooses STAY or LEAVE."
  sound("bell",1,14)
end
local function reset()
  for _,s in ipairs(sessions) do s.pin=nil end
  players={}; sessions={}; current=nil; bets={}; total=0; chip=CONFIG.minChip; mode=nil; screen="menu"
  rosterPage=1
  pressedKey=nil; pressedTimer=nil
  status=speaker and "Choose a game mode" or "Connect a Speaker for sound"
  input=""; account=nil; cardName=nil; cardNameRead=false; result=nil; rotation=0; ballAngle=0
end
local function cardInserted(side)
  if screen~="waiting" or peripheral.getType(side)~="drive" then return end
  local ok,id=pcall(disk.getID,side)
  local nameOK,name=pcall(disk.getLabel,side)
  local ejectOK=pcall(disk.eject,side)
  if not ejectOK then status="Could not eject card."; return end
  if not ok or type(id)~="number" then status="Invalid bank card. Insert another card."; return end
  for _,s in ipairs(sessions) do
    if s.account==id then status="This account is already signed in."; return end
  end
  account=id; cardName=name; cardNameRead=nameOK; input=""; screen="pin"; status="Enter your five-digit PIN."
end
local function waitForCard()
  if #sessions>=CONFIG.maxPlayers then screen="lobby"; status="Table full ("..CONFIG.maxPlayers.." players)."; return end
  screen="waiting"; account=nil; cardName=nil; cardNameRead=false; input=""
  status="Insert bank card."
  local found=false
  for _,side in ipairs(peripheral.getNames()) do
    if peripheral.getType(side)=="drive" then
      found=true
      local ok,present=pcall(disk.isPresent,side)
      if ok and present then cardInserted(side); return end
    end
  end
  if not found then status="No disk drive found. Connect a drive." end
end
local function decisionsDone()
  for _,s in ipairs(sessions) do if not s.decided then return false end end
  return true
end
local function finishDecisions()
  if #sessions==0 then reset(); return end
  if decisionsDone() then
    players={}; bets={}; total=0; current=nil; screen="lobby"
    status="Next round: select the next player or add a card."
  end
end
guard=lb.exitGuard(function() return #players==0 and not fs.exists(CONFIG.journal) end)
loadHistory()
math.randomseed((os.epoch and os.epoch("utc") or math.floor(os.clock()*1000))%2147483647)
draw()
while true do
  local event,side,x,y=guard.pullEvent()
  if event=="casino_admin_exit" then return end
  if event=="disk" and screen=="waiting" then
    cardInserted(side); draw()
  elseif event=="timer" and side==pressedTimer then
    pressedTimer=nil; pressedKey=nil
    if screen=="betting" then draw() end
  elseif event=="timer" and side==clockTimer then
    animateIdleWheel()
    advanceBackground()
    if backgroundFrame%3==0 then drawControl() end
    clockTimer=os.startTimer(backgroundInterval)
  elseif event=="monitor_touch" and (side==CONFIG.monitor or side==controlName) then
    local activeButtons=side==CONFIG.monitor and buttons or uiButtons
    for _,b in ipairs(activeButtons) do
      if x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h then
        sound("hat",0.4,15)
        local a,d=b.action,b.data
        if side==CONFIG.monitor and (a=="chip_preset" or a=="chip_reset" or a=="undo" or a=="submit") then
          pressedKey=a..":"..tostring(d)
          pressedTimer=os.startTimer(0.7)
        end
        if a=="mode" then mode=d; waitForCard()
        elseif a=="bet" then
          if MODES[mode].limit and chip>MODES[mode].limit-total then
            status="Round limit $"..MODES[mode].limit.." reached."
          elseif chip<=MAX_EXACT_WAGER-total then
            bets[#bets+1]={kind=d.kind,value=d.value,label=d.label,amount=chip,color=selectedChip}; total=total+chip
            local stack=chipsFor(d.kind,d.value)
            status="Bet: "..d.label.." +"..chip.." | "..#stack.." chips"
          else status="Amount exceeds safe numeric precision." end
        elseif a=="chip_preset" then
          local value=MODES[mode].chips[d]
          if MODES[mode].additive then
            if value<=MAX_EXACT_WAGER-chip then chip=chip+value; selectedChip=d
            else status="Amount exceeds safe numeric precision." end
          else chip=value; selectedChip=d end
          status="Chip value: "..chip
        elseif a=="chip_reset" then chip=MODES[mode].initial; selectedChip=1; status="Chip reset to "..chip.."."
        elseif a=="undo" then
          local last=table.remove(bets)
          if last then total=total-last.amount; status="Last chip removed" else status="No chips to remove" end
        elseif a=="submit" then
          if total==0 then status="Place at least one chip first"
          else submitPlayer() end
        elseif a=="digit" then
          if #input<5 then input=input..d end
        elseif a=="backspace" then input=input:sub(1,-2)
        elseif a=="cancel" or a=="cancel_card" then
          input=""; account=nil; cardName=nil; cardNameRead=false
          if #sessions==0 then reset() else screen="lobby"; status="Login cancelled." end
        elseif a=="confirm" and screen=="pin" then
          if #input~=5 then status="PIN must contain 5 digits"
          else local pin=input; input=""; login(pin); pin=nil end
        elseif a=="join" then waitForCard()
        elseif handleHelp(a) then
        elseif a=="history" then returnScreen=screen; screen="history"; historyPage=1
        elseif a=="limits" then returnScreen=screen; screen="limits"; limitsPage=1
        elseif a=="limits_prev" then limitsPage=math.max(1,limitsPage-1)
        elseif a=="limits_next" then limitsPage=limitsPage+1
        elseif a=="limits_close" then screen=returnScreen or "menu"; returnScreen=nil
        elseif a=="roster_prev" then rosterPage=math.max(1,rosterPage-1)
        elseif a=="roster_next" then rosterPage=rosterPage+1
        elseif a=="history_newer" then historyPage=math.max(1,historyPage-1)
        elseif a=="history_older" then historyPage=historyPage+1
        elseif a=="history_close" then screen=returnScreen or "menu"; returnScreen=nil
        elseif a=="select" then
          if d==nextSession() then beginPlayer(d) end
        elseif a=="lobby" then current=nil; bets={}; total=0; screen="lobby"; status="Unconfirmed chips removed."
        elseif a=="stay" then d.decided=true; status="Player stays signed in."; finishDecisions()
        elseif a=="leave" then
          if d.roundBet and screen=="lobby" then status="Bet already placed; finish the round first."
          else
            d.pin=nil
            for i,s in ipairs(sessions) do if s==d then table.remove(sessions,i); break end end
            if screen=="results" then finishDecisions()
            elseif #sessions==0 then reset()
            else status="Player signed out; others can continue." end
          end
        elseif a=="spin" then spin()
        end
        draw(); break
      end
    end
  end
end

end
local ok,err=pcall(function() parallel.waitForAny(function() game(table.unpack(args)) end, lb.worker) end)
if guard then guard.restore() end
os.pullEvent=originalPullEvent
if not ok then error(err,0) end
