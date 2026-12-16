-- Dedicated kiosk. On later boots a disk cannot displace this startup.
if settings.get("shell.allow_disk_startup") then
  settings.set("shell.allow_disk_startup",false)
  settings.save()
end
while true do
  local ok,finished=pcall(shell.run,"/leaderboard.lua")
  if ok and finished then return end
  print("Program unavailable. Retrying in 5s.")
  local timer=os.startTimer(5)
  repeat
    local event,id=os.pullEventRaw()
  until event=="timer" and id==timer
end

