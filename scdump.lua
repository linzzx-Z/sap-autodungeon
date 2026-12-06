local RS=game:GetService("ReplicatedStorage")
local lp=game:GetService("Players").LocalPlayer
local FILE="ic_log_"..lp.Name..".txt"
local buf={}
if isfile(FILE) then buf[1]=readfile(FILE) end
local t0=os.clock()
local cnt={}
local function add(s) buf[#buf+1]=string.format("[%.1f] %s",os.clock()-t0,s) end
local function ser(v,d)
 d=d or 0
 if type(v)=="table" then
  if d>2 then return "{...}" end
  local o={}
  for k,x in pairs(v) do o[#o+1]=tostring(k).."="..ser(x,d+1) end
  return "{"..table.concat(o,",").."}"
 end
 return typeof(v)=="Instance" and v:GetFullName() or tostring(v)
end
local function pack(...)
 local o={}
 for i=1,select("#",...) do o[i]=ser((select(i,...))) end
 return table.concat(o,", ")
end
local function limited(key)
 if key:find("Trade",1,true) then return false end
 cnt[key]=(cnt[key] or 0)+1
 return cnt[key]>6
end

add("=== START place "..game.PlaceId.." ===")

local old
old=hookmetamethod(game,"__namecall",function(self,...)
 local m=getnamecallmethod()
 if (m=="FireServer" or m=="InvokeServer") and typeof(self)=="Instance" then
  local a=table.pack(...)
  local name=self:GetFullName()
  if m=="InvokeServer" and name:find("Trade",1,true) then
   local r=table.pack(old(self,...))
   task.defer(function()
    add("OUT "..name..":"..m.."("..pack(table.unpack(a,1,a.n))..") -> "..pack(table.unpack(r,1,r.n)))
   end)
   return table.unpack(r,1,r.n)
  end
  task.defer(function()
   local k="OUT"..name
   if not limited(k) then add("OUT "..name..":"..m.."("..pack(table.unpack(a,1,a.n))..")") end
  end)
 end
 return old(self,...)
end)

local function hook(r)
 if r:IsA("RemoteEvent") or r:IsA("UnreliableRemoteEvent") then
  r.OnClientEvent:Connect(function(...)
   local a=...
   local k="IN"..r:GetFullName()
   if type(a)=="table" and a.Kind then k=k..tostring(a.Kind) end
   if r.Name=="State" then return end
   if not limited(k) then add("IN  "..r:GetFullName().."("..pack(...)..")") end
  end)
 end
end
for _,r in ipairs(RS:GetDescendants()) do hook(r) end
RS.DescendantAdded:Connect(hook)

for _,o in ipairs({workspace,lp,RS}) do
 for n,v in pairs(o:GetAttributes()) do add("ATTR0 "..o.Name.."."..n.."="..tostring(v)) end
 o.AttributeChanged:Connect(function(n) add("ATTR "..o.Name.."."..n.."="..tostring(o:GetAttribute(n))) end)
end

pcall(function()
 local d=require(RS.Shared.Modules.DataReceiver.PlayerData).Get()
 local function f(t,p,n)
  if n>4 then return end
  for k,v in pairs(t) do
   local s=p.."."..tostring(k)
   local l=tostring(k):lower()
   if l:find("essence") or l:find("seal") or l:find("syringe") then add("ITEMDATA "..s.."="..ser(v)) end
   if type(v)=="table" then f(v,s,n+1) end
  end
 end
 f(d,"",0)
end)

local function dump()
 add("=== GUI DUMP ===")
 local function w(o,d)
  if d>5 then return end
  for _,c in ipairs(o:GetChildren()) do
   local i=c.ClassName.." "..c.Name
   if c:IsA("GuiObject") then i=i.." vis="..tostring(c.Visible) end
   if c:IsA("TextLabel") or c:IsA("TextButton") then i=i.." '"..c.Text:sub(1,30).."'" end
   add(string.rep(" ",d)..i)
   w(c,d+1)
  end
 end
 w(lp.PlayerGui,0)
end

local function save() pcall(writefile,FILE,table.concat(buf,"\n")) end
task.spawn(function() while true do task.wait(5) save() end end)

local function lines(f,maxn,cut)
 local o={}
 for _,chunk in ipairs(buf) do
  for l in tostring(chunk):gmatch("[^\n]+") do
   if f(l) then o[#o+1]=l:sub(1,cut) end
  end
 end
 local s=math.max(1,#o-maxn)
 return table.concat(o,"\n",s)
end
local noise={"MoneyGained","SyncPlayer","SystemMessage","ServerClock","StateChanged","PackGrab","Perf.Report"}
local function noisy(l) for _,n in ipairs(noise) do if l:find(n,1,true) then return true end end end

local sg=Instance.new("ScreenGui")
sg.ResetOnSpawn=false
sg.Parent=(gethui and gethui()) or game:GetService("CoreGui")
local marks=0
local function btn(txt,y,fn)
 local b=Instance.new("TextButton")
 b.Size=UDim2.new(0,110,0,34)
 b.Position=UDim2.new(1,-120,0,y)
 b.Text=txt
 b.BackgroundColor3=Color3.fromRGB(230,126,34)
 b.TextColor3=Color3.new(1,1,1)
 b.Parent=sg
 b.Activated:Connect(function() fn(b) end)
end
local function done(b,ok,txt)
 b.Text=ok and "COPIED" or "FAILED"
 task.delay(2,function() b.Text=txt end)
end

btn("DUMP GUI",120,function() dump() save() end)
btn("MARK",160,function() marks+=1 add("##### MARK "..marks.." #####") end)
btn("COPY LOG",200,function(b)
 save()
 done(b,pcall(setclipboard,table.concat(buf,"\n",math.max(1,#buf-1500))),"COPY LOG")
end)
btn("COPY OUT",240,function(b)
 save()
 local t=lines(function(l) return not noisy(l) and (l:find("OUT ",1,true) or l:find("IN  ",1,true) or l:find("MARK",1,true) or l:find("] ATTR ",1,true) or l:find("ITEMDATA",1,true)) end,400,400)
 done(b,pcall(setclipboard,t),"COPY OUT")
end)
btn("COPY GUI",280,function(b)
 save()
 local all={}
 for _,chunk in ipairs(buf) do for l in tostring(chunk):gmatch("[^\n]+") do all[#all+1]=l end end
 local start=1
 for i=#all,1,-1 do if all[i]:find("=== GUI DUMP ===",1,true) then start=i break end end
 local o={}
 for i=start,#all do
  local l=all[i]
  if not (l:find("] OUT ",1,true) or l:find("] IN  ",1,true) or l:find("] ATTR",1,true)) then o[#o+1]=l:sub(1,110) end
  if #o>=450 then break end
 end
 done(b,pcall(setclipboard,table.concat(o,"\n")),"COPY GUI")
end)
