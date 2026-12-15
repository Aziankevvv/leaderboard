-- Password-protected Ctrl+T. Ctrl+R and Ctrl+S are handled by ComputerCraft.
-- POKER_RELEASE=20261215-1
local M={}
local PATH='/poker_admin.txt'
local unpackValues=table.unpack or unpack
local function pack(...) return {n=select('#',...),...} end

function M.install(options)
  options=options or {}
  local password=options.password
  if not password then
    local file=fs.open(PATH,'r')
    if not file then error('Admin password missing. Create /poker_admin.txt on this computer.',0) end
    password=file.readLine(); file.close()
  end
  if type(password)~='string' or password=='' then error('Admin password file is empty.',0) end
  local raw=os.pullEventRaw
  assert(type(raw)=='function','os.pullEventRaw is required')
  local prompt,input,message,authorized=false,'','',false
  local ctrl=false
  local function render()
    if not prompt then return end
    local t=term.current()
    local w,h=t.getSize()
    if h<2 then return end
    t.setBackgroundColor(colors.black); t.setTextColor(colors.yellow)
    t.setCursorPos(1,h-1); t.clearLine(); t.write(('Admin password ('..(message~='' and message or 'Esc cancels')..'):'):sub(1,w))
    t.setTextColor(colors.white); t.setCursorPos(1,h); t.clearLine()
    t.write(string.rep('*',math.min(#input,w)))
    t.setCursorBlink(false)
  end
  local function close()
    prompt=false; input=''; message=''
    pcall(function()
      local t=term.current(); local _,h=t.getSize()
      if h>=2 then t.setCursorPos(1,h-1); t.clearLine(); t.setCursorPos(1,h); t.clearLine() end
    end)
    if options.onClose then pcall(options.onClose) end
  end
  local function canExit()
    return not options.canExit or options.canExit()
  end
  local function pull(filter)
    while true do
      if authorized and canExit() then error('Terminated',0) end
      local ev=pack(raw())
      local name=ev[1]
      if name=='key' and (ev[2]==keys.leftCtrl or ev[2]==keys.rightCtrl) then ctrl=true
      elseif name=='key_up' and (ev[2]==keys.leftCtrl or ev[2]==keys.rightCtrl) then ctrl=false end
      if name=='terminate' or (name=='key' and ctrl and ev[2]==keys.r and not prompt) then
        ctrl=false
        if not prompt then prompt=true; input=''; message=''; render() end
      elseif prompt and (name=='char' or name=='paste') then
        local value=tostring(ev[2] or '')
        input=(input..value):sub(1,64); message=''; render()
      elseif prompt and name=='key' then
        if ev[2]==keys.backspace then input=input:sub(1,-2); message=''; render()
        elseif ev[2]==keys.escape then close()
        elseif ev[2]==keys.enter then
          if input==password then authorized=true; close()
          else input=''; message='Wrong password'; render() end
        end
      elseif not filter or name==filter then
        return unpackValues(ev,1,ev.n)
      end
    end
  end
  return {
    pullEvent=pull,
    draw=render,
  }
end
return M
