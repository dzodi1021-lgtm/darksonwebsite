-- ASTRA X v6 — lifecycle-managed revision. All automation starts OFF.
local Runtime: any = {active=true, connections={}, tasks={}, tweens={}, cleanups={}, errors=0}
local nativeTask = task
local function trackConnection(connection)
    for old in pairs(Runtime.connections) do if not old.Connected then Runtime.connections[old]=nil end end
    Runtime.connections[connection]=true
    return connection
end
local function cleanup(fn) table.insert(Runtime.cleanups,fn) end
local function spawnManaged(delaySeconds,fn,...)
    local args=table.pack(...)
    local thread
    thread=nativeTask.delay(delaySeconds,function()
        if Runtime.active then
            local ok,err=xpcall(function() fn(table.unpack(args,1,args.n)) end,debug.traceback)
            if not ok and Runtime.active then Runtime.errors+=1;warn("[ASTRA] "..tostring(err)) end
        end
        Runtime.tasks[coroutine.running()]=nil
    end)
    Runtime.tasks[thread]=true
    return thread
end
local task = {
    spawn=function(fn,...) return spawnManaged(0,fn,...) end,
    defer=function(fn,...) return spawnManaged(0,fn,...) end,
    delay=spawnManaged,
    wait=function(seconds) return nativeTask.wait(seconds) end,
    cancel=function(thread) Runtime.tasks[thread]=nil;pcall(nativeTask.cancel,thread) end,
}
local function dispose()
    if not Runtime.active then return end
    Runtime.active=false
    for connection in pairs(Runtime.connections) do connection:Disconnect() end
    table.clear(Runtime.connections)
    for thread in pairs(Runtime.tasks) do
        if thread~=coroutine.running() then pcall(nativeTask.cancel,thread) end
    end
    table.clear(Runtime.tasks)
    for obj,record in pairs(Runtime.tweens) do
        record.connection:Disconnect();record.tween:Cancel();record.tween:Destroy()
        Runtime.tweens[obj]=nil
    end
    for i=#Runtime.cleanups,1,-1 do pcall(Runtime.cleanups[i]) end
    table.clear(Runtime.cleanups)
end
local function replaceMethod(owner,key,makeReplacement)
    if type(owner)~="table" or type(owner[key])~="function" then return false end
    local original=owner[key]
    local replacement=makeReplacement(original)
    owner[key]=replacement
    cleanup(function() if owner[key]==replacement then owner[key]=original end end)
    return true
end
local function every(name,interval,fn,inline)
    local elapsed,busy=0,false
    local heartbeat=game:GetService("RunService").Heartbeat
    local connection=heartbeat:Connect(function(dt)
        elapsed+=dt
        if not Runtime.active or busy or elapsed<interval then return end
        elapsed=0;busy=true
        local function run()
            local ok,err=xpcall(fn,debug.traceback)
            busy=false
            if not ok then Runtime.errors+=1;warn("[ASTRA:"..name.."] "..tostring(err)) end
        end
        if inline then run() else task.spawn(run) end
    end)
    return trackConnection(connection)
end

--╔═══════════════════════════════════════════════════════════╗
--║              ★  A S T R A   X  ★   v3.0                ║
--║         Professional Exploit Hub — supercat games       ║
--║               Made by @1vm5  |  2025                    ║
--╚═══════════════════════════════════════════════════════════╝

local function boot()
-- services
local Players   = game:GetService("Players")
local RS        = game:GetService("RunService")
local UIS       = game:GetService("UserInputService")
local TS        = game:GetService("TweenService")
local Rep       = game:GetService("ReplicatedStorage")
local CS        = game:GetService("CollectionService")
local Lighting  = game:GetService("Lighting")
local WS        = game.Workspace
local LP        = Players.LocalPlayer
local Cam       = WS.CurrentCamera
local flowModule=Rep:WaitForChild("FlowClient",15)
assert(flowModule,"FlowClient unavailable in this place")
local FC = (require :: any)(flowModule)

-- shorthands
local U    = UDim2.new
local UD   = UDim.new
local V3   = Vector3.new
local CF   = CFrame.new
local C3   = Color3.fromRGB
local TI   = TweenInfo.new
local FNT  = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)
local FNTM = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.SemiBold)
local FNTB = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local FNTS = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.SemiBold)

local TW_FAST   = TI(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TW_SMOOTH = TI(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TW_SLOW   = TI(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

local function TW(inst,props,ti)
    if not Runtime.active or not inst.Parent then return end
    local previous=Runtime.tweens[inst]
    if previous then previous.connection:Disconnect();previous.tween:Cancel();previous.tween:Destroy() end
    local tween=TS:Create(inst,ti or TW_FAST,props)
    local record={tween=tween}
    record.connection=tween.Completed:Connect(function()
        record.connection:Disconnect()
        if Runtime.tweens[inst]==record then Runtime.tweens[inst]=nil end
        tween:Destroy()
    end)
    Runtime.tweens[inst]=record
    tween:Play()
end

----------------------------------------------
-- THEME — clean, minimal, dark
----------------------------------------------
local COL = {
    bg        = C3(13, 11, 11),
    sidebar   = C3(16, 13, 14),
    content   = C3(24, 21, 22),
    topbar    = C3(12, 10, 11),
    card      = C3(37, 33, 34),
    accent    = C3(129, 148, 255),
    accentDim = C3(46, 49, 70),
    accentGlw = C3(129, 148, 255),
    text      = C3(230, 230, 235),
    textSub   = C3(180, 185, 196),
    textDim   = C3(144, 151, 165),
    border    = C3(46, 42, 44),
    togOff    = C3(55, 57, 63),
    togOn     = C3(129, 148, 255),
    sliderBg  = C3(46, 42, 44),
    sliderFill= C3(129, 148, 255),
    success   = C3(67, 181, 129),
    err       = C3(237, 66, 69),
    warn      = C3(250, 166, 26),
    red       = C3(237, 66, 69),
    statusBar = C3(14, 14, 18),
}

----------------------------------------------
-- STATE
----------------------------------------------
local S = {
    GodMode=false, NoFallDmg=false, AntiRagdoll=false,
    BulletTracers=false, RainbowTracers=false, TracerLifetime=1,
    KillAura=false, KillAuraRange=25, WantedTarget=3, WantedActive=false,
    RapidFire=false, FireRate=900, FullAuto=false, NoSpread=false,
    SilentAim=false, SilentAimFOV=150, SilentAimBone="Head", Aim360=false, Wallbang=false,
    AimUnarmed=false, Triggerbot=false, TriggerInterval=150,
    AimUnarmed=false, Triggerbot=false,
    RGBWeapon=false, RGBSpeed=1, TracerR=129, TracerG=148, TracerB=255,
    NoPush=false, MultiPellet=false, PelletCount=3, NPCPenetration=false,
    NoRecoil=false, InfAmmo=false,
    Speed=false, SpeedVal=50,
    InfJump=false, Noclip=false,
    Fly=false, FlySpeed=80,
    ThirdPerson=false, PersistBoost=false,
    SprintMult=1, StrengthMult=1,
    AutoCollectCash=false, AutoCollectCredz=false, AutoCollectCandy=false,
    LootMagnet=false, AutoEquipLoot=false,
    AutoBreak=false, AutoBreakRange=60,
    AutoHeal=false, AutoHealThreshold=50,
    AutoPawnFarm=false, AutoEnd=false, AutoFarm=false,
    PlayerESP=false, NPCESP=false, BreakableESP=false,
    LootESP=false, CashESP=false, Fullbright=false,
    VehicleSpeed=false, VehicleSpeedVal=200,
    VehicleAcceleration=false, VehicleAccelerationVal=2,
    InfFuel=false, VehicleGodMode=false,
    DrawFOV=false,
}

-- PlayerGui keeps normal UI input callbacks at supported permissions.
local espParent=LP:WaitForChild("PlayerGui")
local parents={espParent}
local hidden
pcall(function() hidden=gethui() end)
if hidden and hidden~=espParent then table.insert(parents,hidden) end
for _,parent in ipairs(parents) do
    local previous=parent:FindFirstChild("AstraX")
    if previous then
        local unload=previous:FindFirstChild("AstraUnload")
        if unload and unload:IsA("BindableEvent") then unload:Fire()
        else warn("[ASTRA] Legacy hub detected. Rejoin once to clear its untracked hooks and loops.") end
        previous:Destroy()
    end
end
----------------------------------------------
-- UTILS
----------------------------------------------
local function char()  return LP.Character end
local function hrp()   local c=char(); return c and c:FindFirstChild("HumanoidRootPart") end
local function hum()   local c=char(); return c and c:FindFirstChildOfClass("Humanoid") end
local function alive() local h=hum(); return h and h.Health > 0 end
local function myPos() local r=hrp(); return r and r.Position or V3(0,0,0) end

local function tp(pos) local r=hrp(); if r then r.CFrame=CF(pos) end end

local function nearNPCs(range)
    local t,p = {},myPos()
    local nf = WS:FindFirstChild("NPCs")
    if nf then
        for _,npc in nf:GetChildren() do
            if npc:IsA("Model") then
                local h = npc:FindFirstChildOfClass("Humanoid")
                local r = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart
                if h and r and h.Health>0 then
                    local d=(r.Position-p).Magnitude
                    if d<=range then table.insert(t,{model=npc,hum=h,root=r,dist=d}) end
                end
            end
        end
    end
    table.sort(t,function(a,b) return a.dist<b.dist end)
    return t
end

local function nearPlayers(range)
    local t,p = {},myPos()
    for _,pl in Players:GetPlayers() do
        if pl~=LP and pl.Character then
            local r=pl.Character:FindFirstChild("HumanoidRootPart")
            if r then
                local d=(r.Position-p).Magnitude
                if d<=range then table.insert(t,{player=pl,hrp=r,dist=d}) end
            end
        end
    end
    table.sort(t,function(a,b) return a.dist<b.dist end)
    return t
end

local function getGroundY(pos)
    local p = RaycastParams.new()
    p.FilterType = Enum.RaycastFilterType.Exclude
    local ex = {}
    local c=char(); if c then table.insert(ex,c) end
    local lf=WS:FindFirstChild("Loot"); if lf then table.insert(ex,lf) end
    p.FilterDescendantsInstances = ex
    local r = WS:Raycast(pos+V3(0,10,0), V3(0,-200,0), p)
    return r and (r.Position.Y+0.5) or pos.Y
end

local function getTools()
    local t  = {}
    local bp = LP:FindFirstChild("Backpack")
    local c  = char()
    if bp then for _,tool in bp:GetChildren() do if tool:IsA("Tool") and not tool:HasTag("Undroppable") then table.insert(t,tool) end end end
    if c  then for _,tool in c:GetChildren()  do if tool:IsA("Tool") and not tool:HasTag("Undroppable") then table.insert(t,tool) end end end
    return t
end

local function getVehicle()
    local h=hum(); if not h then return nil end
    local seat = h.SeatPart
    if not seat then return nil end
    local mdl = seat:FindFirstAncestorWhichIsA("Model")
    if mdl and mdl.Parent == WS:FindFirstChild("Vehicles") then return mdl end
    if mdl and mdl.Parent and mdl.Parent.Parent == WS:FindFirstChild("Vehicles") then return mdl.Parent end
    -- climb up to find vehicle root
    local cur = seat.Parent
    while cur and cur ~= WS do
        if cur.Parent == WS:FindFirstChild("Vehicles") then return cur end
        cur = cur.Parent
    end
    return nil
end

local function findNearestPawnShop()
    local p = myPos()
    local best, bestDist = nil, math.huge
    for _,d in WS:GetDescendants() do
        if d.Name == "CallBell" and d:IsA("BasePart") then
            local dist = (d.Position - p).Magnitude
            if dist < bestDist then
                bestDist = dist
                best = d
            end
        end
    end
    return best, bestDist
end

-- connection manager
local conns = {}
local function cn(name, conn)
    if conns[name] then pcall(function() conns[name]:Disconnect() end) end
    conns[name] = conn
end

----------------------------------------------
-- DEBUG
----------------------------------------------
local debugLog = {}
local debugCounters = {
    cashCollected=0, credzCollected=0, itemsSold=0,
    objectsBroken=0, cyclesCompleted=0, errors=0,
    fuelRefilled=0, lootGrabbed=0,
}

local function dbg(cat, msg)
    local e = string.format("[%s] [%s] %s", os.date("%H:%M:%S"), cat, msg)
    table.insert(debugLog, e)
    if #debugLog > 300 then table.remove(debugLog, 1) end
end
local function dbgErr(cat, msg) debugCounters.errors+=1; dbg("ERR:"..cat, msg) end

----------------------------------------------
-- DAMAGETO OPEN
----------------------------------------------
local _dtoCache = nil
local function getDamageToOpen()
    if _dtoCache then return _dtoCache end
    if FC.DamageToOpen then _dtoCache=FC.DamageToOpen; return _dtoCache end
    -- No speculative CoreGui module fallback.
    return _dtoCache
end

-- Verified client interfaces; no global remote/namecall hook.
local Data = (require :: any)(Rep:WaitForChild("Data"))
local Packages = (require :: any)(Rep:WaitForChild("Packages"))
local inventoryBusy=false
local toggleRefresh={}
local function setState(key,value)
    S[key]=value
    if toggleRefresh[key] then for _,refresh in ipairs(toggleRefresh[key]) do refresh() end end
end
local function itemPart(item)
    if not item then return nil end
    if item:IsA("BasePart") then return item end
    if item:IsA("Model") then return item.PrimaryPart or item:FindFirstChildWhichIsA("BasePart",true) end
    local owner=item.Parent
    if owner and owner:IsA("Model") then return owner.PrimaryPart or owner:FindFirstChildWhichIsA("BasePart",true) end
    return nil
end
local function isWeapon(tool)
    local config=Data.Tools.GetToolConfig(tool:GetAttribute("BaseTool") or tool.Name)
    return config~=nil or tool:GetAttribute("Ammo")~=nil or tool:GetAttribute("AmmoType")~=nil
end

-- Retain instance references until restoration; executor wrappers may be collected
-- even while the underlying Roblox instance remains parented.
local ownedProperties={}
local function ownProperty(obj,key,value,group)
    local values=ownedProperties[obj]
    if not values then values={};ownedProperties[obj]=values end
    local record=values[key]
    if not record then record={original=obj[key],group=group};values[key]=record end
    record.written=value
    if obj[key]~=value then obj[key]=value end
end
local function restoreProperties(group)
    for obj,values in pairs(ownedProperties) do
        if obj.Parent==nil then
            ownedProperties[obj]=nil
            continue
        end
        for key,record in pairs(values) do
            if not group or record.group==group then
                pcall(function() if obj[key]==record.written then obj[key]=record.original end end)
                values[key]=nil
            end
        end
        if next(values)==nil then ownedProperties[obj]=nil end
    end
end
cleanup(function() restoreProperties(nil) end)

local function guardedCall(category,fn,...)
    if type(fn)~="function" then dbgErr(category,"API unavailable");return false end
    local result=table.pack(pcall(fn,...))
    if not result[1] then dbgErr(category,tostring(result[2])) end
    return table.unpack(result,1,result.n)
end
local function waitActive(seconds,predicate)
    local deadline=os.clock()+seconds
    repeat
        if not Runtime.active or (predicate and not predicate()) then return false end
        task.wait(math.min(0.1,math.max(deadline-os.clock(),0)))
    until os.clock()>=deadline
    return Runtime.active and (not predicate or predicate())
end

-- GetToolConfig is read once when a gun equips. Return a copy, never mutate the shared config.
cleanup(function()
    if S.InfAmmo or S.RapidFire or S.FullAuto or S.NoSpread or S.NoPush or S.MultiPellet or S.NPCPenetration or S.Triggerbot then
        S.InfAmmo=false;S.RapidFire=false;S.FullAuto=false;S.NoSpread=false;S.NoPush=false;S.MultiPellet=false;S.NPCPenetration=false;S.Triggerbot=false
        local c,h=char(),hum()
        local tool=c and c:FindFirstChildOfClass("Tool")
        if h and tool and h.Health>0 then
            h:UnequipTools()
            h:EquipTool(tool)
        end
    end
end)
local ammoCopies=setmetatable({},{__mode="k"})
replaceMethod(Data.Tools,"GetToolConfig",function(original)
    return function(...)
        local config=original(...)
        if type(config)~="table" or not config.magCapacity then return config end
        if not (S.InfAmmo or S.RapidFire or S.FullAuto or S.NoSpread or S.NoPush or S.MultiPellet or S.NPCPenetration) then return config end
        local signature=tostring(S.InfAmmo)..tostring(S.RapidFire)..tostring(S.FireRate)..tostring(S.FullAuto)..tostring(S.NoSpread)..tostring(S.NoPush)..tostring(S.MultiPellet)..tostring(S.PelletCount)..tostring(S.NPCPenetration)
        if not (S.InfAmmo or S.RapidFire or S.FullAuto or S.NoSpread or S.NoPush or S.MultiPellet or S.NPCPenetration or S.Triggerbot) then return config end
        local signature=tostring(S.InfAmmo)..tostring(S.RapidFire)..tostring(S.FireRate)..tostring(S.FullAuto)..tostring(S.NoSpread)..tostring(S.NoPush)..tostring(S.MultiPellet)..tostring(S.PelletCount)..tostring(S.NPCPenetration)..tostring(S.Triggerbot)
        local entry=ammoCopies[config]
        if not entry or entry.signature~=signature then
            local copy=table.clone(config)
            if S.InfAmmo then copy.infiniteAmmo=true end
            if S.RapidFire then copy.maxRpm=math.clamp(S.FireRate,60,1200) end
            if S.FullAuto then copy.mode="auto" end
            if S.FullAuto or S.Triggerbot then copy.mode="auto" end
            if S.NoSpread then copy.inaccuracy=0 end
            if S.NoPush then copy.pushForce=nil end
            if S.MultiPellet then copy.pellets=math.clamp(S.PelletCount,1,5) end
            if S.NPCPenetration then copy.collateral=3 end
            entry={signature=signature,copy=copy};ammoCopies[config]=entry
        end
        return entry.copy
    end
end)
local function refreshEquippedWeapon()
    if inventoryBusy then return end
    local c,h,bp=char(),hum(),LP:FindFirstChild("Backpack")
    local tool=c and c:FindFirstChildOfClass("Tool")
    if not h or not bp or not tool or not isWeapon(tool) then return end
    inventoryBusy=true
    task.spawn(function()
        local ok,err=xpcall(function()
            h:UnequipTools()
            if waitActive(0.2) and char()==c and tool.Parent==bp and h.Health>0 then h:EquipTool(tool) end
        end,debug.traceback)
        inventoryBusy=false
        if not ok then dbgErr("AMMO",err) end
    end)
end
local rateRefreshTask=nil
local function scheduleWeaponRefresh()
    if rateRefreshTask then task.cancel(rateRefreshTask) end
    rateRefreshTask=task.delay(.25,function() rateRefreshTask=nil;refreshEquippedWeapon() end)
end
cleanup(function() table.clear(ammoCopies) end)

-- Use the actual client handlers, preserving all return values and restoring on unload.
for _,pair in ipairs({{FC.Camera,"Recoil"},{FC.Viewmodel,"Recoil"}}) do
    replaceMethod(pair[1],pair[2],function(original)
        return function(...) if S.NoRecoil then return end;return original(...) end
    end)
end
local cameraMenuOpen=function() return false end
local cameraRestore
local function restoreCamera()
    if not cameraRestore then return end
    local r=cameraRestore;cameraRestore=nil
    LP.CameraMode=r.mode;LP.CameraMaxZoomDistance=r.max;LP.CameraMinZoomDistance=r.min
    UIS.MouseIconEnabled=r.icon;UIS.MouseBehavior=r.mouse
    local current=WS.CurrentCamera
    if current then current.CameraSubject=hum() or r.subject end
end
local function applyThirdPerson(on)
    if not on then restoreCamera();return end
    local current=WS.CurrentCamera
    if not cameraRestore then
        cameraRestore={mode=LP.CameraMode,min=LP.CameraMinZoomDistance,max=LP.CameraMaxZoomDistance,
            icon=UIS.MouseIconEnabled,mouse=UIS.MouseBehavior,subject=current and current.CameraSubject}
    end
    LP.CameraMode=Enum.CameraMode.Classic
    LP.CameraMaxZoomDistance=12;LP.CameraMinZoomDistance=5
    if current and hum() then current.CameraSubject=hum() end
end
cleanup(restoreCamera)
local viewCursor=FC.LocalStates.GetValue("viewCursor")
local guiService=game:GetService("GuiService")
RS:BindToRenderStep("AstraThirdPersonMouse",Enum.RenderPriority.Camera.Value+5,function()
    if not Runtime.active or not S.ThirdPerson then return end
    local h=hum()
    local free=viewCursor:get() or cameraMenuOpen() or UIS:GetFocusedTextBox()~=nil or guiService.MenuIsOpen or not h or h.Health<=1
    UIS.MouseBehavior=free and Enum.MouseBehavior.Default or Enum.MouseBehavior.LockCenter
    UIS.MouseIconEnabled=free
end)
cleanup(function() RS:UnbindFromRenderStep("AstraThirdPersonMouse") end)

-- Only the game's Draggables center ray gets its origin corrected. Other rays
-- (bullets, camera collision, lighting, etc.) retain their original behavior.
local draggableScript=flowModule:FindFirstChild("Draggables")
local pickupRayCorrections=0
local previousNamecall
local pickupHook
pickupHook=newcclosure(function(self,...)
    local method=getnamecallmethod()
    if Runtime.active and S.ThirdPerson and method=="ViewportPointToRay" and self==WS.CurrentCamera and getcallingscript()==draggableScript then
        local args=table.pack(...)
        local ray=previousNamecall(self,table.unpack(args,1,args.n))
        local head=char() and char():FindFirstChild("Head")
        if head then
            pickupRayCorrections+=1
            local forward=math.max(0,(head.Position-ray.Origin):Dot(ray.Direction))
            return Ray.new(ray.Origin+ray.Direction*forward,ray.Direction)
        end
        return ray
    end
    return previousNamecall(self,...)
end)
previousNamecall=hookmetamethod(game,"__namecall",pickupHook)
cleanup(function()
    local mt=getrawmetatable(game)
    if mt and mt.__namecall==pickupHook then hookmetamethod(game,"__namecall",previousNamecall) end
end)
replaceMethod(FC.Camera,"SetMode_event",function(original)
    return function(firstPerson,...)
        if S.ThirdPerson then applyThirdPerson(true);return end
        return original(firstPerson,...)
    end
end)
trackConnection(WS:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    Cam=WS.CurrentCamera
    if S.ThirdPerson then applyThirdPerson(true) end
end))
trackConnection(LP.CharacterAdded:Connect(function(c)
    task.spawn(function()
        local h=c:WaitForChild("Humanoid",10)
        if not Runtime.active or char()~=c or not h then return end
        if S.ThirdPerson then applyThirdPerson(true) end
    end)
end))

-- Vehicle controller consumes GetSpec() on each update. One cached copy per vehicle.
local vehicleCopies=setmetatable({},{__mode="k"})
replaceMethod(Packages.Vehicle,"GetSpec",function(original)
    return function(vehicle,...)
        local spec,layout=original(vehicle,...)
        if not (S.VehicleSpeed or S.VehicleAcceleration) or not spec or vehicle~=getVehicle() then return spec,layout end
        local record=vehicleCopies[vehicle]
        if not record or record.original~=spec then record={original=spec,copy=table.clone(spec)};vehicleCopies[vehicle]=record end
        record.copy.topSpeedMPH=S.VehicleSpeed and math.clamp(S.VehicleSpeedVal,30,500)/1.609344 or spec.topSpeedMPH
        local multiplier=S.VehicleAcceleration and math.clamp(S.VehicleAccelerationVal,1,8) or 1
        record.copy.acceleration=spec.acceleration*multiplier
        record.copy.torque=spec.torque*math.sqrt(multiplier)
        return record.copy,layout
    end
end)
cleanup(function() table.clear(vehicleCopies) end)

local currentWeather=nil
local serverWeather=FC.WeatherClient.GetWeather()
local originalWeather=FC.WeatherClient.SetWeather_event
replaceMethod(FC.WeatherClient,"SetWeather_event",function(original)
    return function(preset)
        serverWeather=preset
        return original(currentWeather or preset)
    end
end)
local function setWeather(preset)
    currentWeather=preset
    setState("Fullbright",false)
    restoreProperties("lighting")
    originalWeather(preset or serverWeather)
end
cleanup(function() if currentWeather then pcall(originalWeather,serverWeather) end end)

replaceMethod(FC.ModifiersClient,"Get",function(original)
    return function(key,...) if S.NoFallDmg and key=="fallDamage" then return false end;return original(key,...) end
end)
replaceMethod(FC.PlayerDamage,"TakeDamage",function(original)
    return function(...) if S.GodMode then return end;return original(...) end
end)
replaceMethod(FC.DamageVehicle,"Damage",function(original)
    return function(vehicle,...)
        if S.VehicleGodMode and vehicle==getVehicle() then return end
        return original(vehicle,...)
    end
end)
local aimCandidates={}
local lastAimTarget=nil
local function armedNPC(model)
    if not model:IsA("Model") or not model:HasTag("NPC") or model:HasTag("PlayerCharacter") or Players:GetPlayerFromCharacter(model) then return false end
    local h=model:FindFirstChildOfClass("Humanoid")
    if not h or h.Health<=0 then return false end
    if S.AimUnarmed then return true end
    local name=model.Name:lower()
    if name:match("officer$") or name:find("soldier",1,true) or name:find("military",1,true) or name:find("swat",1,true) then return true end
    for _,item in ipairs(model:GetChildren()) do
        if item:IsA("Tool") then
            local config=Data.Tools.GetToolConfig(item:GetAttribute("BaseTool") or item.Name)
            if type(config)=="table" and type(config.damage)=="number" and config.magCapacity then return true end
        end
    end
    return false
end
local function refreshAimCandidates()
    table.clear(aimCandidates)
    if not (S.SilentAim or S.Wallbang or S.Triggerbot) then return end
    local npcs=WS:FindFirstChild("NPCs")
    if npcs then
        for _,model in ipairs(npcs:GetChildren()) do
            if armedNPC(model) then
                local part=model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
                if part and part:IsA("BasePart") then table.insert(aimCandidates,{model=model,part=part,heli=false}) end
            end
        end
    end
    for _,model in ipairs(CS:GetTagged("PoliceHeli")) do
        local health=model:GetAttribute("Health")
        if model:IsDescendantOf(WS) and not model:GetAttribute("Destroyed") and (type(health)~="number" or health>0) then
            local part=model:FindFirstChild("Root",true) or (model:IsA("Model") and model.PrimaryPart)
            if part and part:IsA("BasePart") then table.insert(aimCandidates,{model=model,part=part,heli=true}) end
        end
    end
end
every("aim-candidates",.2,refreshAimCandidates,true)
cleanup(function() table.clear(aimCandidates) end)
local visibilityParams=RaycastParams.new()
visibilityParams.FilterType=Enum.RaycastFilterType.Exclude
local visibilityCharacter,visibilityEffects
local function targetVisible(origin,part,model)
    local character,effects=char(),WS:FindFirstChild("Effects")
    if character~=visibilityCharacter or effects~=visibilityEffects then
        local excluded={}
        if character then table.insert(excluded,character) end
        if effects then table.insert(excluded,effects) end
        visibilityParams.FilterDescendantsInstances=excluded
        visibilityCharacter,visibilityEffects=character,effects
    end
    local hit=WS:Raycast(origin,part.Position-origin,visibilityParams)
    return not hit or hit.Instance:IsDescendantOf(model)
end
local function selectAimTarget(origin,range,requireVisible)
    local camera=WS.CurrentCamera
    if not camera then return nil end
    local best,score=nil,math.huge
    local center=camera.ViewportSize*.5
    for _,candidate in ipairs(aimCandidates) do
        local part,model=candidate.part,candidate.model
        local h=not candidate.heli and model:FindFirstChildOfClass("Humanoid")
        local alive=candidate.heli and not model:GetAttribute("Destroyed") and (model:GetAttribute("Health") or 1)>0 or h and h.Health>0
        if alive and part.Parent and model:IsDescendantOf(WS) and not Players:GetPlayerFromCharacter(model) then
            local delta=part.Position-origin
            local distanceSquared=delta:Dot(delta)
            if distanceSquared>.000001 and distanceSquared<=range*range then
                local value,inFOV=distanceSquared,S.Aim360
                if not S.Aim360 then
                    local screen,visible=camera:WorldToViewportPoint(part.Position)
                    local dx,dy=screen.X-center.X,screen.Y-center.Y
                    value=dx*dx+dy*dy
                    inFOV=visible and value<=S.SilentAimFOV*S.SilentAimFOV
                end
                if inFOV and value<score and (not requireVisible or targetVisible(origin,part,model)) then
                    best=part;score=value
                end
            end
        end
    end
    return best
end
local pendingWallbang={}
replaceMethod(FC.BulletsClient,"raycast",function(original)
    return function(options,...)
        if not S.Wallbang or not pendingWallbang[options] then return original(options,...) end
        local origin,direction=options.from,options.direction
        if typeof(origin)~="Vector3" or typeof(direction)~="Vector3" or direction.Magnitude<.001 then return original(options,...) end
        if options.length then direction=direction.Unit*options.length end
        local targets={}
        for _,candidate in ipairs(aimCandidates) do
            if candidate.model.Parent and not Players:GetPlayerFromCharacter(candidate.model) then table.insert(targets,candidate.model) end
        end
        local params=RaycastParams.new();params.FilterType=Enum.RaycastFilterType.Include;params.FilterDescendantsInstances=targets
        local hit=WS:Raycast(origin,direction,params)
        if not hit then return original(options,...) end
        return {success=true,hit=hit.Instance,distance=hit.Distance,normal=hit.Normal,intersectionPoint=hit.Position,
            material=hit.Material,from=origin,direction=direction}
    end
end)
cleanup(function() table.clear(pendingWallbang) end)

-- Hold Mouse1 while an eligible target is available. The gun's automatic
-- mode and configured RPM own the shot cadence, including Rapid Fire.
local triggerBinding=nil
local triggerBusy=false
local triggerEngaged=false
local triggerNext=0
local triggerStarts=0
local triggerStatus="disabled"
local function releaseTrigger()
    if not triggerEngaged then return end
    triggerEngaged=false
    triggerBusy=false
    triggerBinding=nil
    if type(mouse1release)=="function" then pcall(mouse1release) end
end
cleanup(releaseTrigger)
trackConnection(UIS.WindowFocusReleased:Connect(releaseTrigger))
every("triggerbot",1/30,function()
    triggerStatus=not S.Triggerbot and "disabled" or inventoryBusy and "equipping" or cameraMenuOpen() and "hub open" or viewCursor:get() and "inventory / modal" or UIS:GetFocusedTextBox() and "typing" or guiService.MenuIsOpen and "Roblox menu" or "searching"
    if triggerStatus~="searching" then releaseTrigger();return end
    local character,h=char(),hum()
    local tool=character and character:FindFirstChildOfClass("Tool")
    if not h or h.Health<=1 or h:GetAttribute("Downed")==true or not tool then triggerStatus="no ready weapon";releaseTrigger();return end
    local config=Data.Tools.GetToolConfig(tool:GetAttribute("BaseTool") or tool.Name)
    if type(config)~="table" or not config.magCapacity then triggerStatus="unsupported weapon";releaseTrigger();return end
    local ammo=tool:GetAttribute("Ammo")
    if not S.InfAmmo and type(ammo)=="number" and ammo<=0 then releaseTrigger();return end
    local camera=WS.CurrentCamera
    if not camera then releaseTrigger();return end
    local origin=camera.CFrame.Position
    if S.SilentAim then
        if not selectAimTarget(origin,1000,not S.Wallbang) then triggerStatus="no eligible target";releaseTrigger();return end
    else
        local options={from=origin,direction=camera.CFrame.LookVector*1000,config=config}
        if S.Wallbang then pendingWallbang[options]=true end
        local ok,hit=pcall(FC.BulletsClient.raycast,options)
        pendingWallbang[options]=nil
        if not ok or not hit or not hit.hit then releaseTrigger();return end
        local eligible=false
        for _,candidate in ipairs(aimCandidates) do
            local model=candidate.model
            local targetHum=model:FindFirstChildOfClass("Humanoid")
            local alive=candidate.heli and not model:GetAttribute("Destroyed") and (model:GetAttribute("Health") or 1)>0 or targetHum and targetHum.Health>0
            if alive and hit.hit:IsDescendantOf(model) then eligible=true;break end
        end
        if not eligible then releaseTrigger();return end
    end
    if type(mouse1press)~="function" or type(mouse1release)~="function" then
        triggerStatus="mouse input unavailable";releaseTrigger();return
    end
    if triggerEngaged and triggerBinding~=tool then releaseTrigger();triggerNext=os.clock()+.05;return end
    -- Periodically re-arm after a reload or an interrupted activation.
    if triggerEngaged then
        triggerStatus="firing"
        if os.clock()>=triggerNext then releaseTrigger();triggerNext=os.clock()+.04 end
        return
    end
    if os.clock()<triggerNext then return end
    local ok,err=pcall(mouse1press)
    if ok then
        triggerBinding=tool;triggerEngaged=true;triggerBusy=true
        triggerStarts+=1;triggerNext=os.clock()+1;triggerStatus="firing"
    else
        triggerStatus="mouse input failed";triggerNext=os.clock()+.5
        pcall(mouse1release);dbgErr("TRIGGER",tostring(err))
    end
end,true)

local coloredTool=nil
local rgbParts={}
every("weapon-rgb",.05,function()
    local c=char()
    local tool=c and c:FindFirstChildOfClass("Tool")
    if not S.RGBWeapon or tool~=coloredTool then
        restoreProperties("weapon-rgb");table.clear(rgbParts);coloredTool=nil
        if S.RGBWeapon and tool and isWeapon(tool) then
            coloredTool=tool
            for _,part in ipairs(tool:GetDescendants()) do
                if part:IsA("BasePart") then table.insert(rgbParts,part) end
            end
        end
    end
    if not S.RGBWeapon then return end
    local color=Color3.fromHSV((os.clock()*.12*S.RGBSpeed)%1,.85,1)
    for _,part in ipairs(rgbParts) do
        if part.Parent then
            ownProperty(part,"Color",color,"weapon-rgb")
            ownProperty(part,"Material",Enum.Material.Neon,"weapon-rgb")
        end
    end
end)
cleanup(function() table.clear(rgbParts) end)

local tracerFolder=Instance.new("Folder")
tracerFolder.Name="AstraTracers";tracerFolder.Parent=WS:FindFirstChild("Effects") or WS
local tracerPool={}
local tracerCursor=0
local tracerColorKey,staticTracerColor
local function traceShot(from,to)
    if not S.BulletTracers or typeof(from)~="Vector3" or typeof(to)~="Vector3" then return end
    if (to-from).Magnitude<0.01 then return end
    tracerCursor=tracerCursor%32+1
    local record=tracerPool[tracerCursor]
    if not record then
        local part=Instance.new("Part")
        part.Name="TracerAnchor";part.Anchored=true;part.CanCollide=false;part.CanQuery=false;part.CanTouch=false
        part.Transparency=1;part.Size=Vector3.new(.01,.01,.01);part.Parent=tracerFolder
        local a=Instance.new("Attachment");a.Parent=part
        local b=Instance.new("Attachment");b.Parent=part
        local beam=Instance.new("Beam");beam.Attachment0=a;beam.Attachment1=b
        beam.FaceCamera=true;beam.Width0=.065;beam.Width1=.025;beam.LightEmission=1
        beam.Segments=1;beam.Parent=part
        record={part=part,a=a,b=b,beam=beam,expires=0};tracerPool[tracerCursor]=record
    end
    record.part.Position=from;record.a.Position=Vector3.zero;record.b.Position=to-from
    if S.RainbowTracers then
        record.beam.Color=ColorSequence.new(Color3.fromHSV((os.clock()*.2)%1,.7,1))
    else
        local colorKey=S.TracerR*65536+S.TracerG*256+S.TracerB
        if tracerColorKey~=colorKey then tracerColorKey=colorKey;staticTracerColor=ColorSequence.new(C3(S.TracerR,S.TracerG,S.TracerB)) end
        record.beam.Color=staticTracerColor
    end
    record.beam.Enabled=true;record.expires=os.clock()+S.TracerLifetime
end
every("tracers",.05,function()
    for _,record in ipairs(tracerPool) do
        if record.beam.Enabled and (not S.BulletTracers or os.clock()>=record.expires) then record.beam.Enabled=false end
    end
end,true)
cleanup(function() tracerFolder:Destroy();table.clear(tracerPool) end)
replaceMethod(FC.BulletsClient,"shootProjectile",function(original)
    return function(options,...)
        local outgoing=options
        if S.SilentAim and type(options)=="table" and typeof(options.from)=="Vector3" and typeof(options.direction)=="Vector3" then
            local ok,result=pcall(function()
                local length=options.length or options.direction.Magnitude
                local target=selectAimTarget(options.from,length,S.Triggerbot and not S.Wallbang)
                lastAimTarget=target
                if target then
                    local copy=table.clone(options)
                    copy.to=nil;copy.direction=(target.Position-options.from).Unit*options.direction.Magnitude
                    return copy
                end
                return nil
            end)
            if ok and result then outgoing=result end
        end
        if S.Wallbang and type(outgoing)=="table" then pendingWallbang[outgoing]=true end
        local result=table.pack(pcall(original,outgoing,...))
        if type(outgoing)=="table" then pendingWallbang[outgoing]=nil end
        if not result[1] then error(result[2],0) end
        for i=1,result.n-1 do result[i]=result[i+1] end
        result[result.n]=nil;result.n-=1
        if S.BulletTracers and type(outgoing)=="table" then
            pcall(function()
                local hit=result[1]
                local destination=type(hit)=="table" and hit.intersectionPoint
                local origin=type(hit)=="table" and hit.from or outgoing.from
                if typeof(destination)~="Vector3" then
                    local direction=type(hit)=="table" and hit.direction or outgoing.direction
                    destination=origin+direction
                end
                traceShot(origin,destination)
            end)
        end
        return table.unpack(result,1,result.n)
    end
end)

----------------------------------------------
--  ██╗   ██╗██╗
--  ██║   ██║██║
--  ██║   ██║██║
--  ╚██████╔╝██║
--   ╚═════╝ ╚═╝
----------------------------------------------

local function mk(class, parent, props)
    local i = Instance.new(class)
    if props then
        for k,v in props do
            if     k=="BT"  then i.BackgroundTransparency=v
            elseif k=="BC"  then i.BackgroundColor3=v
            elseif k=="TC"  then i.TextColor3=v
            elseif k=="TS"  then i.TextSize=math.max(v,12)
            elseif k=="TXA" then i.TextXAlignment=Enum.TextXAlignment[v]
            else pcall(function() i[k]=v end) end
        end
    end
    i.Parent=parent
    return i
end

local function mkCorner(i,r) local c=Instance.new("UICorner"); c.CornerRadius=UD(0,r or 6); c.Parent=i; return c end
local function mkPad(i,t,b,l,r)
    local p=Instance.new("UIPadding"); p.Parent=i
    if t then p.PaddingTop=UD(0,t) end
    if b then p.PaddingBottom=UD(0,b) end
    if l then p.PaddingLeft=UD(0,l) end
    if r then p.PaddingRight=UD(0,r) end
    return p
end
local function mkLayout(i,pad,dir)
    local l=Instance.new("UIListLayout"); l.Padding=UD(0,pad or 4)
    l.SortOrder=Enum.SortOrder.LayoutOrder; l.FillDirection=dir or Enum.FillDirection.Vertical
    l.Parent=i; return l
end
local function mkStroke(i,col,thick)
    local s=Instance.new("UIStroke"); s.Color=col or COL.border; s.Thickness=thick or 1
    s.ApplyStrokeMode=Enum.ApplyStrokeMode.Border; s.Parent=i; return s
end

----------------------------------------------
-- GUI
----------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "AstraX"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.IgnoreGuiInset = true
local unload=Instance.new("BindableEvent");unload.Name="AstraUnload";unload.Parent=gui
trackConnection(unload.Event:Connect(dispose))
trackConnection(gui.Destroying:Connect(dispose))
cleanup(function() if gui.Parent then gui:Destroy() end end)
pcall(function() gui.Parent = espParent end)
if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end

-- main window
local main = mk("Frame", gui, {
    Size = U(0,800,0,580),
    AnchorPoint = Vector2.new(0.5,0.5), Position = U(0.5,0,0.5,0),
    BC = COL.bg, BT = 0, BorderSizePixel = 0,
    ClipsDescendants = true,
})
mkCorner(main, 8)
local uiScale=mk("UIScale",main,{Scale=1})
local function fitWindow()
    local camera=WS.CurrentCamera
    if camera then uiScale.Scale=math.clamp(math.min((camera.ViewportSize.X-24)/800,(camera.ViewportSize.Y-24)/580),0.1,1) end
end
fitWindow()
local viewportConnection
local function watchViewport()
    if viewportConnection then viewportConnection:Disconnect() end
    local camera=WS.CurrentCamera
    viewportConnection=camera and trackConnection(camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitWindow)) or nil
    fitWindow()
end
trackConnection(WS:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport))
watchViewport()
cleanup(function() if viewportConnection then viewportConnection:Disconnect() end end)
mkStroke(main, COL.border, 1)

----------------------------------------------
-- TOPBAR
----------------------------------------------
local topbar = mk("Frame", main, {
    Size = U(1,0,0,50),
    BC = COL.topbar, BT = 0.75, BorderSizePixel = 0,
})

-- title
local titleLbl = mk("TextLabel", topbar, {
    Size = U(0,180,0,25), Position = U(0,68,0,5),
    BC = COL.topbar, BT = 1,
    Text = 'ASTRA<font color="#8194FF">X</font>', RichText=true, TC = COL.text, TS = 19,
    FontFace = FNTB,
    TXA = "Left", TextYAlignment = Enum.TextYAlignment.Center,
})

local logo=mk("ImageLabel",topbar,{Size=U(0,40,0,40),Position=U(0,16,0,5),BT=1,Image="",ScaleType=Enum.ScaleType.Fit})
mk("TextLabel",topbar,{Size=U(0,300,0,16),Position=U(0,68,0,29),BT=1,Text="by @1vm5 and @celexsource",TC=COL.textSub,TS=12,FontFace=FNT,TXA="Left"})
mkCorner(logo,10)
task.spawn(function()
    local ok,result=pcall(function()
        local path="reference-ui-icon-v1.png"
        if not isfile(path) then
            local response=request({Url="https://i.postimg.cc/0jpcGFjZ/image.png",Method="GET"})
            assert(type(response)=="table" and response.StatusCode==200,"Icon download failed")
            assert(response.Body:sub(1,8)==string.char(137,80,78,71,13,10,26,10),"Invalid PNG")
            writefile(path,response.Body)
        end
        return getcustomasset(path)
    end)
    if Runtime.active and ok then logo.Image=result end
end)
-- close button
local closeBtn = mk("TextButton", topbar, {
    Size = U(0,30,0,30), Position = U(1,-36,0.5,-15),
    BC = COL.topbar, BT = 1, Text = "×", TC = COL.textSub, TS = 18,
    FontFace = FNTB, AutoButtonColor = false,
})
local unloadDialog
local function confirmUnload()
    if unloadDialog and unloadDialog.Parent then return end
    local overlay=mk("TextButton",gui,{Name="UnloadConfirmation",Size=U(1,0,1,0),BC=C3(0,0,0),BT=0.35,Text="",AutoButtonColor=false,ZIndex=100})
    unloadDialog=overlay
    local box=mk("Frame",overlay,{Size=U(0,410,0,166),AnchorPoint=Vector2.new(.5,.5),Position=U(.5,0,.5,0),BC=COL.card,BorderSizePixel=0,ZIndex=101})
    mkCorner(box,7);mkStroke(box,COL.border,1)
    mk("TextLabel",box,{Position=U(0,20,0,18),Size=U(1,-40,0,72),BT=1,Text="If you continue it will fully unload the script, are you sure to do that ?",TextWrapped=true,TC=COL.text,TS=15,FontFace=FNTM,ZIndex=102})
    local no=mk("TextButton",box,{Name="No",Position=U(0,20,1,-56),Size=U(.5,-30,0,36),BC=COL.bg,Text="No",TC=COL.text,TS=14,FontFace=FNTM,ZIndex=102,AutoButtonColor=false})
    local yes=mk("TextButton",box,{Name="Yes",Position=U(.5,10,1,-56),Size=U(.5,-30,0,36),BC=COL.accent,Text="Yes",TC=COL.bg,TS=14,FontFace=FNTB,ZIndex=102,AutoButtonColor=false})
    mkCorner(no,4);mkCorner(yes,4)
    trackConnection(no.Activated:Connect(function() overlay:Destroy();unloadDialog=nil end))
    trackConnection(yes.Activated:Connect(function() gui:Destroy() end))
end
trackConnection(closeBtn.Activated:Connect(confirmUnload))

-- minimize
local minBtn = mk("TextButton", topbar, {
    Size = U(0,30,0,30), Position = U(1,-66,0.5,-15),
    BC = COL.topbar, BT = 1, Text = "—", TC = COL.textSub, TS = 14,
    FontFace = FNTB, AutoButtonColor = false,
})
local minimized = false
cameraMenuOpen=function() return gui.Enabled and not minimized end
trackConnection(minBtn.MouseButton1Click:Connect(function()
    minimized = not minimized
    local contentArea = main:FindFirstChild("ContentArea")
    local sideFrame = main:FindFirstChild("SideFrame")
    if contentArea then contentArea.Visible = not minimized end
    if sideFrame then sideFrame.Visible = not minimized end
    TW(main,{Size=minimized and U(0,800,0,50) or U(0,800,0,580)},TW_SMOOTH)
end))

-- drag
local dragging, dragStart, startPos
trackConnection(UIS.WindowFocusReleased:Connect(function() dragging=false end))
trackConnection(gui:GetPropertyChangedSignal("Enabled"):Connect(function() dragging=false end))
trackConnection(topbar.InputBegan:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
        dragging=true; dragStart=input.Position; startPos=main.Position
    end
end))
trackConnection(UIS.InputEnded:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then dragging=false end
end))
trackConnection(UIS.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch) then
        local delta=input.Position-dragStart
        local viewport=WS.CurrentCamera.ViewportSize
        local half=main.AbsoluteSize*0.5
        local center=Vector2.new(startPos.X.Scale*viewport.X+startPos.X.Offset+delta.X,startPos.Y.Scale*viewport.Y+startPos.Y.Offset+delta.Y)
        main.Position=U(0,math.clamp(center.X,half.X+4,math.max(half.X+4,viewport.X-half.X-4)),0,math.clamp(center.Y,half.Y+4,math.max(half.Y+4,viewport.Y-half.Y-4)))
    end
end))

----------------------------------------------
-- SIDEBAR
----------------------------------------------
local sideFrame = mk("Frame", main, {
    Name = "SideFrame",
    Size = U(0,220,1,-50), Position = U(0,0,0,50),
    BC = COL.sidebar, BT = 0.48, BorderSizePixel = 0,
})

mkCorner(sideFrame,4)

local searchBox=mk("TextBox",sideFrame,{
    Size=U(1,-20,0,36),Position=U(0,10,0,8),BC=COL.card,BT=0.3,Text="",
    PlaceholderText="Search",PlaceholderColor3=COL.textSub,TC=COL.text,TS=13,
    FontFace=FNT,ClearTextOnFocus=false,TextXAlignment=Enum.TextXAlignment.Left,BorderSizePixel=0,
})
mkCorner(searchBox,6);mkPad(searchBox,0,0,12,8)
local nav=mk("ScrollingFrame",sideFrame,{
    Size=U(1,-16,1,-128),Position=U(0,8,0,54),BT=1,BorderSizePixel=0,
    CanvasSize=U(0,0,0,0),AutomaticCanvasSize=Enum.AutomaticSize.Y,ScrollBarThickness=2,ScrollBarImageColor3=COL.border,
})
local profile=mk("Frame",sideFrame,{Name="ProfileFooter",Size=U(1,-16,0,56),Position=U(0,8,1,-64),BC=COL.bg,BT=0.12,BorderSizePixel=0})
mkCorner(profile,5)
local avatar=mk("ImageLabel",profile,{Name="PlayerAvatar",Size=U(0,40,0,40),Position=U(0,4,0,8),BC=COL.accentDim,Image="rbxthumb://type=AvatarHeadShot&id="..LP.UserId.."&w=150&h=150",ScaleType=Enum.ScaleType.Fit,BorderSizePixel=0})
mkCorner(avatar,20)
task.spawn(function()
    local ok,url,ready=pcall(Players.GetUserThumbnailAsync,Players,LP.UserId,Enum.ThumbnailType.HeadShot,Enum.ThumbnailSize.Size150x150)
    if Runtime.active and avatar.Parent and ok and ready then avatar.Image=url end
end)
mk("TextLabel",profile,{Size=U(1,-57,0,22),Position=U(0,49,0,7),BT=1,Text=LP.DisplayName,TC=COL.text,TS=14,FontFace=FNTB,TXA="Left",TextTruncate=Enum.TextTruncate.AtEnd})
mk("TextLabel",profile,{Size=U(1,-57,0,18),Position=U(0,49,0,29),BT=1,Text="@"..LP.Name,TC=COL.textSub,TS=12,FontFace=FNT,TXA="Left",TextTruncate=Enum.TextTruncate.AtEnd})
----------------------------------------------
-- CONTENT
----------------------------------------------
local contentArea = mk("CanvasGroup", main, {
    Name = "ContentArea",
    Size = U(1,-220,1,-50), Position = U(0,220,0,50),
    BC = COL.content, BT = 0, BorderSizePixel = 0,
    ClipsDescendants = true,
})

----------------------------------------------
-- TABS
----------------------------------------------
local tabNames = {"Combat","Weapons","Movement","Autofarm","Visuals","Vehicle","Stars","Settings"}
local tabFrames = {}
local tabButtons = {}
local activeTab = nil

local sideLayout = mkLayout(nav, 4)
mkPad(nav, 0, 0, 0, 4)

-- Static vector symbols: no downloaded icon pack or animated render loop.
local function drawTabIcon(parent,index)
    local function bar(x,y,w,h,angle)
        local part=mk("Frame",parent,{Position=U(0,x,0,y),Size=U(0,w,0,h),BC=COL.accentGlw,BorderSizePixel=0,Rotation=angle or 0})
        mkCorner(part,1);return part
    end
    local function ring(x,y,w,h)
        local part=mk("Frame",parent,{Position=U(0,x,0,y),Size=U(0,w,0,h),BT=1,BorderSizePixel=0})
        mkCorner(part,math.min(w,h)/2);mkStroke(part,COL.accentGlw,1.6)
    end
    if index==1 then ring(6,6,11,11);bar(10,2,2,5);bar(10,16,2,5);bar(2,10,5,2);bar(16,10,5,2)
    elseif index==2 then bar(4,6,15,5);bar(5,10,4,8);bar(11,10,2,4)
    elseif index==3 then bar(4,7,10,2,-35);bar(4,13,10,2,35);bar(11,7,10,2,-35);bar(11,13,10,2,35)
    elseif index==4 then ring(5,5,13,13);bar(13,3,6,3);bar(4,17,6,3)
    elseif index==5 then ring(3,7,17,10);ring(9,9,5,5)
    elseif index==6 then ring(6,3,11,11);bar(8,14,8,2,45);bar(10,14,8,2,-45)
    elseif index==7 then bar(3,10,17,7);bar(6,5,11,6);bar(4,16,4,4);bar(15,16,4,4)
    elseif index==8 then mk("TextLabel",parent,{Size=U(1,0,1,0),BT=1,Text="★",TC=COL.accentGlw,TS=19,FontFace=FNTB})
    elseif index==9 then bar(4,7,8,2,35);bar(4,12,8,2,-35);bar(12,16,7,2)
    else for n=0,2 do bar(3,5+n*6,17,2);bar(6+(n%2)*8,3+n*6,3,6) end end
end

for i, name in tabNames do
    -- tab button
    local btn = mk("TextButton", nav, {
        Size = U(1,0,0,35),
        BC = COL.sidebar, BT = 1,
        Text = "", TC = COL.textSub, TS = 14,
        FontFace = FNTM, TXA = "Left",
        AutoButtonColor = false, LayoutOrder = i,
    })
    mkCorner(btn, 5)
    local badge=mk("Frame",btn,{Size=U(0,23,0,23),Position=U(0,9,0.5,-11),BC=COL.accent,BT=1})
    mkCorner(badge,6)
    drawTabIcon(badge,({Combat=1,Weapons=2,Movement=3,Autofarm=4,Visuals=5,Vehicle=7,Stars=8,Debug=9,Settings=10})[name])
    mk("TextLabel",btn,{Size=U(1,-48,1,0),Position=U(0,42,0,0),BT=1,Text=name,TC=COL.text,TS=14,FontFace=FNTM,TXA="Left"})

    -- tab content frame
    local frame = mk("ScrollingFrame", contentArea, {
        Size = U(1,0,1,0), Position = U(0,0,0,0),
        BC = COL.content, BT = 1, BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = COL.accent,
        CanvasSize = U(0,0,0,0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = false,
    })
    mkLayout(frame, 0)
    mkPad(frame, 14, 14, 16, 16)

    tabFrames[name] = frame
    tabButtons[name] = btn

    trackConnection(btn.MouseButton1Click:Connect(function()
        if activeTab == name then return end
        -- deselect old
        if activeTab then
            tabButtons[activeTab].BackgroundTransparency = 1
            tabButtons[activeTab].TextColor3 = COL.textSub
            tabFrames[activeTab].Visible = false
        end
        -- select new
        activeTab = name
        btn.BackgroundTransparency = 0.85
        btn.BackgroundColor3 = COL.accent
        btn.TextColor3 = COL.text
        frame.Visible = true
        contentArea.GroupTransparency=0.65
        TW(contentArea,{GroupTransparency=0},TW_SMOOTH)
        frame.Position=U(0,10,0,0)
        TW(frame,{Position=U(0,0,0,0)},TW_SMOOTH)
    end))

    trackConnection(btn.MouseEnter:Connect(function()
        if activeTab ~= name then
            TW(btn, {BackgroundTransparency = 0.9, BackgroundColor3 = COL.card})
        end
    end))
    trackConnection(btn.MouseLeave:Connect(function()
        if activeTab ~= name then
            TW(btn, {BackgroundTransparency = 1})
        end
    end))
end

----------------------------------------------
-- Search matches sidebar names without rebuilding controls.
trackConnection(searchBox:GetPropertyChangedSignal("Text"):Connect(function()
    local query=searchBox.Text:lower()
    for name,button in pairs(tabButtons) do button.Visible=string.find(name:lower(),query,1,true)~=nil end
end))
-- COMPONENT BUILDERS
----------------------------------------------
local function mkSection(parent, title, order)
    local lbl = mk("TextLabel", parent, {
        Size = U(1,0,0,32), BC = COL.content, BT = 1,
        Text = title, TC = COL.textSub, TS = 11,
        FontFace = FNTS, TXA = "Left", LayoutOrder = order or 0,
    })
    return lbl
end

local function mkDivider(parent, order)
    local d = mk("Frame", parent, {
        Size = U(1,0,0,1), BC = COL.border, BT = 0,
        BorderSizePixel = 0, LayoutOrder = order or 0,
    })
    return d
end

local descriptions={
    GodMode="Blocks local helicopter and fall damage. NPC damage still applies.",
    NoFallDmg="Disables the local fall-damage (i don't even know why there is fall damage in the code)",
    AntiRagdoll="Disables local ragdoll constraints while enabled. (same as nofalldmg)",
    KillAura="Targets nearby NPCs; players require Friendly Fire.",
    SilentAim="Targets armed NPCs and police helicopters. Never selects players.",
    Aim360="Targets enemies behind you too. Uses nearest-target priority.",
    AimUnarmed="Also includes civilian NPCs. Players are always excluded.",
    Triggerbot="Auto-fires at eligible targets. Hide the hub to enable firing.",
    Triggerbot="hide the hub to start",
    Wallbang="Bullet penetration for armed NPCs and helicopters; server acceptance varies.",
    RGBWeapon="Animated color on your equipped weapon, visible locally.",
    NoPush="Removes weapon kickback force on your character.",
    MultiPellet="Sets pellets per shot for standard guns. Re-equip to apply.",
    NPCPenetration="Allows standard bullets to pass through up to 3 extra NPCs.",
    DrawFOV="Shows the targeting radius around your crosshair.",
    InfAmmo="Applies when equipped. Does not change your inventory.",
    RapidFire="Uses the selected fire rate after re-equipping.",
    FullAuto="Hold the trigger to keep firing.",
    NoSpread="Removes spread from the equipped weapon config.",
    NoRecoil="Disables camera and viewmodel recoil.",
    BulletTracers="Draws a colored line from each shot to its impact.",
    RainbowTracers="Changes tracer colors between shots.",
    InfFuel="Keeps the local engine running and hides low-fuel warnings.",
    VehicleSpeed="Overrides the top-speed limit of your current vehicle.",
    VehicleAcceleration="Boosts acceleration and torque on your current vehicle.",
    VehicleGodMode="Filters local damage requests for your vehicle only.",
    ThirdPerson="Hide this menu to lock aim. F opens inventory and frees the cursor.",
    Fullbright="Brightens your view; restores lighting when disabled.",
    Speed="Overrides your local walking speed.",
    InfJump="Jump again while airborne.", Noclip="Pass through obstacles locally.",
    Fly="Use movement keys to fly; adjust speed below.",
    PlayerESP="Highlights other players.", NPCESP="Highlights NPCs.",
    BreakableESP="Highlights breakable objects.", LootESP="Highlights dropped loot.",
    CashESP="Highlights cash pickups.",
}
local featureSetters={}
local function mkToggle(parent, label, stateKey, order, callback)
    local row = mk("Frame", parent, {
        Size = U(1,0,0,70), BC = COL.card, BT = 0,
        BorderSizePixel = 0, LayoutOrder = order or 0,
    })

    mk("TextLabel", row, {
        Size = U(1,-60,0,23), Position = U(0,0,0,9),
        BC = COL.content, BT = 1, Text = label,
        TC = COL.text, TS = 16, FontFace = FNTM, TXA = "Left",
    })

    mk("TextLabel",row,{Size=U(1,-68,0,30),Position=U(0,0,0,32),BT=1,
        Text=descriptions[stateKey] or "",TC=COL.textSub,TS=14,FontFace=FNT,
        TXA="Left",TextWrapped=true,TextYAlignment=Enum.TextYAlignment.Top})
    mkPad(row,0,0,14,14)
    mk("Frame",row,{Size=U(1,28,0,1),Position=U(0,-14,1,-1),BC=COL.content,BorderSizePixel=0})
    local togBg = mk("Frame", row, {
        Size = U(0,36,0,18), Position = U(1,-40, 0.5, -9),
        BC = S[stateKey] and COL.togOn or COL.togOff, BT = 0,
    })
    mkCorner(togBg, 9)

    local togCircle = mk("Frame", togBg, {
        Size = U(0,14,0,14), Position = S[stateKey] and U(0,20,0,2) or U(0,2,0,2),
        BC = C3(255,255,255), BT = 0,
    })
    mkCorner(togCircle, 7)

    local togBtn = mk("TextButton", row, {
        Size = U(1,0,1,0), BC = COL.content, BT = 1,
        Text = "", AutoButtonColor = false,
    })

    toggleRefresh[stateKey]=toggleRefresh[stateKey] or {}
    table.insert(toggleRefresh[stateKey],function()
        local on=S[stateKey]
        TW(togBg,{BackgroundColor3=on and COL.togOn or COL.togOff},TW_SMOOTH)
        TW(togCircle,{Position=on and U(0,20,0,2) or U(0,2,0,2),BackgroundColor3=on and COL.bg or COL.text},TW_SMOOTH)
    end)
    featureSetters[stateKey]=function(on)
        if S[stateKey]==on then return end
        setState(stateKey,on)
        dbg("TOGGLE",label.." → "..(on and "ON" or "OFF"))
        if callback then callback(on) end
    end
    trackConnection(togBtn.Activated:Connect(function() featureSetters[stateKey](not S[stateKey]) end))

    return row
end

local activeSlide=nil
trackConnection(UIS.InputChanged:Connect(function(input)
    if activeSlide and gui.Enabled and (input.UserInputType==Enum.UserInputType.MouseMovement or input==activeSlide.input) then activeSlide.update(input) end
end))
trackConnection(UIS.InputEnded:Connect(function(input)
    if activeSlide and (input.UserInputType==Enum.UserInputType.MouseButton1 or input==activeSlide.input) then activeSlide=nil end
end))
trackConnection(UIS.WindowFocusReleased:Connect(function() activeSlide=nil end))
trackConnection(gui:GetPropertyChangedSignal("Enabled"):Connect(function() activeSlide=nil end))
cleanup(function() activeSlide=nil end)
local sliderSetters={}
local function mkSlider(parent, label, stateKey, min, max, order, callback)
    local row = mk("Frame", parent, {
        Size = U(1,0,0,56), BC = COL.card, BT = 0,
        BorderSizePixel = 0, LayoutOrder = order or 0,
    })

    mkPad(row,8,8,14,14)
    mk("Frame",row,{Size=U(1,28,0,1),Position=U(0,-14,1,7),BC=COL.content,BorderSizePixel=0})
    local valLabel = mk("TextLabel", row, {
        Size = U(0,45,0,22), Position = U(1,-192,0,9),
        BC = COL.content, BT = 1, Text = tostring(S[stateKey]),
        TC = COL.textSub, TS = 13, FontFace = FNTM,
    })

    mk("TextLabel", row, {
        Size = U(1,-195,1,0), Position = U(0,0,0,0),
        TextWrapped=true,
        BC = COL.content, BT = 1, Text = label,
        TC = COL.text, TS = 14, FontFace = FNTM, TXA = "Left",
    })

    local track = mk("Frame", row, {
        Size = U(0,130,0,5), Position = U(1,-136,0.5,-2),
        BC = COL.sliderBg, BT = 0,
    })
    mkCorner(track, 3)

    local pct = (S[stateKey]-min)/(max-min)
    local fill = mk("Frame", track, {
        Size = U(pct,0,1,0), BC = COL.sliderFill, BT = 0,
    })
    mkCorner(fill, 3)

    local knob = mk("Frame", track, {
        Size = U(0,12,0,12), Position = U(pct,-6,0.5,-6),
        BC = C3(255,255,255), BT = 0, ZIndex = 2,
    })
    mkCorner(knob, 6)


    local sliderBtn = mk("TextButton", track, {
        Size = U(1,10,1,14), Position = U(0,-5,0,-7),
        BC = COL.content, BT = 1, Text = "", ZIndex = 3,
    })

    local function applyValue(value)
        local step=stateKey=="WantedTarget" and 0.5 or 1
        local val=math.clamp(math.floor(value/step+0.5)*step,min,max)
        local rel=(val-min)/(max-min)
        if S[stateKey]==val then return end
        S[stateKey] = val
        TW(fill,{Size=U(rel,0,1,0)},TW_FAST)
        TW(knob,{Position=U(rel,-6,0.5,-6)},TW_FAST)
        valLabel.Text = tostring(val)
        if callback then callback(val) end
    end
    sliderSetters[stateKey]=applyValue
    local function updateSlider(input)
        local rel=math.clamp((input.Position.X-track.AbsolutePosition.X)/math.max(track.AbsoluteSize.X,1),0,1)
        applyValue(min+rel*(max-min))
    end

    trackConnection(sliderBtn.InputBegan:Connect(function(input)
        if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
            activeSlide={input=input,update=updateSlider}
            updateSlider(input)
        end
    end))
    return row
end

local function mkButton(parent, label, order, callback)
    local btn = mk("TextButton", parent, {
        Size = U(1,0,0,42), BC = COL.card, BT = 0,
        Text = label, TC = COL.text, TS = 14,
        FontFace = FNTM, AutoButtonColor = false,
        LayoutOrder = order or 0,
    })
    btn.TextXAlignment=Enum.TextXAlignment.Left
    mkPad(btn,0,0,14,14)
    mk("TextLabel",btn,{Size=U(0,22,1,0),Position=U(1,-22,0,0),BT=1,Text="›",TC=COL.accent,TS=22,FontFace=FNTB})
    mk("Frame",btn,{Size=U(1,28,0,1),Position=U(0,-14,1,-1),BC=COL.content,BorderSizePixel=0})

    trackConnection(btn.MouseEnter:Connect(function() TW(btn,{BackgroundColor3=COL.accentDim}) end))
    trackConnection(btn.MouseLeave:Connect(function() TW(btn,{BackgroundColor3=COL.card}) end))
    trackConnection(btn.MouseButton1Click:Connect(function()
        TW(btn, {BackgroundColor3=COL.accentDim})
        task.delay(0.15, function() TW(btn, {BackgroundColor3=COL.card}) end)
        if callback then callback() end
    end))
    return btn
end

local function mkInfo(parent, text, order)
    local lbl = mk("TextLabel", parent, {
        Size = U(1,0,0,20), BC = COL.content, BT = 1,
        Text = text, TC = COL.textSub, TS = 13,
        FontFace = FNT, TXA = "Left", LayoutOrder = order or 0,
        TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y,
    })
    return lbl
end

----------------------------------------------
-- NOTIFICATION SYSTEM
----------------------------------------------
local notifContainer = mk("Frame", gui, {
    Size = U(0,280,0,300), Position = U(1,-290,0,10),
    BC = C3(0,0,0), BT = 1, BorderSizePixel = 0,
    ClipsDescendants = false,
})
mkLayout(notifContainer, 6)

local function notify(text, duration, ntype)
    duration = duration or 3
    ntype = ntype or "info"
    local accentCol = ntype=="success" and COL.success or ntype=="error" and COL.err or ntype=="warn" and COL.warn or COL.accent

    local card = mk("Frame", notifContainer, {
        Size = U(1,0,0,0), BC = COL.bg, BT = 0,
        BorderSizePixel = 0, AutomaticSize = Enum.AutomaticSize.Y,
        ClipsDescendants = true,
    })
    mkCorner(card, 8)
    mkStroke(card, accentCol, 1)

    -- accent bar
    mk("Frame", card, {
        Size = U(0,3,1,0), Position = U(0,0,0,0),
        BC = accentCol, BT = 0, BorderSizePixel = 0,
    })

    local lbl = mk("TextLabel", card, {
        Size = U(1,-16,0,0), Position = U(0,12,0,0),
        BC = COL.bg, BT = 1, Text = text,
        TC = COL.text, TS = 14, FontFace = FNTM,
        TXA = "Left", TextWrapped = true,
        AutomaticSize = Enum.AutomaticSize.Y,
    })
    mkPad(lbl, 8, 8, 0, 0)

    -- slide in
    card.Position = U(1,0,0,0)
    TW(card, {Position = U(0,0,0,0)}, TW_SMOOTH)

    task.delay(duration, function()
        TW(card, {Position = U(1,0,0,0)}, TW_SMOOTH)
        task.wait(0.3)
        card:Destroy()
    end)
end

----------------------------------------------
-- TOGGLE VISIBILITY
----------------------------------------------
trackConnection(UIS.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        gui.Enabled = not gui.Enabled
    end
end))

----------------------------------------------
-- FOV CIRCLE
----------------------------------------------
local fovCircle = Drawing.new("Circle")
cleanup(function() fovCircle:Remove() end)
fovCircle.Thickness = 1.5
fovCircle.Color = COL.accent
fovCircle.Transparency = 0.6
fovCircle.NumSides = 64
fovCircle.Filled = false
fovCircle.Visible = false

trackConnection(RS.RenderStepped:Connect(function()
    if S.DrawFOV and S.SilentAim and not S.Aim360 then
        fovCircle.Visible = true
        fovCircle.Position = Vector2.new(Cam.ViewportSize.X/2, Cam.ViewportSize.Y/2)
        fovCircle.Radius = S.SilentAimFOV
    else
        fovCircle.Visible = false
    end
end))

----------------------------------------------
-- ═══════════════════════════════════════════
--             CORE SYSTEMS
-- ═══════════════════════════════════════════
----------------------------------------------

-- ALWAYS ON
cn("antiafk", trackConnection(LP.Idled:Connect(function()
    local vu = game:GetService("VirtualUser")
    vu:CaptureController()
    vu:ClickButton2(Vector2.new())
    dbg("SYS","Anti-AFK fired")
end)))

-- anti-yeet
every("antiyeet",0.1,function()
    local r=hrp(); if not r then return end
    if S.Fly and r.Velocity.Magnitude > 280 then
        r.Velocity = r.Velocity.Unit * 280
        r.AssemblyLinearVelocity = r.AssemblyLinearVelocity.Unit * 280
    end
end)

----------------------------------------------
-- HOOKS
----------------------------------------------

-- Damage filtering uses the client handler only; never fight replicated Health.

-- Weapon, camera and vehicle adapters are installed above.

-- COMBAT LOOPS
----------------------------------------------

-- Kill Aura
every("killaura",0.4,function()
    if not S.KillAura then return end
    if not alive() then return end
    local npcs = nearNPCs(S.KillAuraRange)
    for _, n in npcs do
        pcall(function()
            FC.NPCs.Damage(n.hum, 999)
        end)
    end
    local friendlyFire=FC.ModifiersClient.Get("friendlyFire")
    local plrs = friendlyFire and nearPlayers(S.KillAuraRange) or {}
    for _, p in plrs do
        pcall(function()
            FC.PlayerDamage.HitPlayer(p.player, false)
        end)
    end
end)

-- Anti Ragdoll
every("antiragdoll",0.25,function()
    if not S.AntiRagdoll then restoreProperties("ragdoll");return end
    local c = char(); if not c then return end
    for _, d in c:GetDescendants() do
        if d:IsA("BallSocketConstraint") or d:IsA("HingeConstraint") then
            ownProperty(d,"Enabled",false,"ragdoll")
        end
    end
end)

local originalMovementMultiplier=FC.Movement.SetSpeedMultiplier
local baseMovementMultiplier=1
local lastSprintFactor=nil
replaceMethod(FC.Movement,"SetSpeedMultiplier",function(original)
    return function(value)
        baseMovementMultiplier=type(value)=="number" and value>0 and value or 1
        lastSprintFactor=nil
        return original(baseMovementMultiplier)
    end
end)
replaceMethod(FC.PlayerLoadoutClient,"GetStrengthMult",function(original)
    return function(...) return original(...)*math.clamp(S.StrengthMult,1,10) end
end)
every("sprint-multiplier",0.1,function()
    local h=hum()
    local sprinting=FC.LocalStates.GetValue("sprinting"):get()
    local factor=(h and h.Health>0 and h:GetAttribute("Downed")~=true and sprinting) and S.SprintMult or 1
    if factor~=lastSprintFactor then lastSprintFactor=factor;originalMovementMultiplier(baseMovementMultiplier*factor) end
end)
cleanup(function() originalMovementMultiplier(baseMovementMultiplier) end)

----------------------------------------------
-- MOVEMENT
----------------------------------------------
every("speed",0.1,function()
    if not S.Speed then restoreProperties("speed");return end
    local h=hum(); if h then ownProperty(h,"WalkSpeed",S.SpeedVal,"speed") end
end)

cn("infjump", trackConnection(UIS.JumpRequest:Connect(function()
    if not S.InfJump then return end
    local h=hum(); if h then h:ChangeState(Enum.HumanoidStateType.Jumping) end
end)))

cn("noclip", trackConnection(RS.Stepped:Connect(function()
    if not S.Noclip then restoreProperties("noclip");return end
    local c=char(); if not c then return end
    for _, p in c:GetDescendants() do
        if p:IsA("BasePart") then ownProperty(p,"CanCollide",false,"noclip") end
    end
end)))

-- Fly
local flyBV, flyBG
cleanup(function() if flyBV then flyBV:Destroy() end;if flyBG then flyBG:Destroy() end end)
every("fly",0,function()
    if S.Fly then
        local r=hrp(); if not r then return end
        if flyBV and flyBV.Parent~=r then flyBV:Destroy();flyBV=nil;if flyBG then flyBG:Destroy();flyBG=nil end end
        if not flyBV then
            flyBV=Instance.new("BodyVelocity"); flyBV.MaxForce=V3(1e6,1e6,1e6); flyBV.Velocity=V3(0,0,0); flyBV.Parent=r
            flyBG=Instance.new("BodyGyro"); flyBG.MaxTorque=V3(1e6,1e6,1e6); flyBG.P=1e4; flyBG.Parent=r
        end
        flyBG.CFrame=Cam.CFrame
        local dir=V3(0,0,0)
        if UIS:IsKeyDown(Enum.KeyCode.W) then dir=dir+Cam.CFrame.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.S) then dir=dir-Cam.CFrame.LookVector end
        if UIS:IsKeyDown(Enum.KeyCode.A) then dir=dir-Cam.CFrame.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.D) then dir=dir+Cam.CFrame.RightVector end
        if UIS:IsKeyDown(Enum.KeyCode.Space) then dir=dir+V3(0,1,0) end
        if UIS:IsKeyDown(Enum.KeyCode.LeftShift) then dir=dir-V3(0,1,0) end
        flyBV.Velocity = dir.Magnitude>0 and dir.Unit*S.FlySpeed or V3(0,0,0)
    else
        if flyBV then flyBV:Destroy(); flyBV=nil end
        if flyBG then flyBG:Destroy(); flyBG=nil end
    end
end)

-- Autofarm removed: no collection, teleport, pawn or gate workers.

-- ESP
----------------------------------------------
local espFolder = Instance.new("Folder"); espFolder.Name="AstraESP"; espFolder.Parent=gui

local espObjects={}
local function updateESP()
    local wanted={}
    local count=0
    local function add(part,text,color)
        if not part or not part:IsDescendantOf(WS) or count>=160 then return end
        count+=1;wanted[part]=true
        local entry=espObjects[part]
        if not entry then
            local bb=mk("BillboardGui",espFolder,{Size=U(0,160,0,30),AlwaysOnTop=true,StudsOffset=V3(0,3,0),Adornee=part,MaxDistance=500})
            local lbl=mk("TextLabel",bb,{Size=U(1,0,1,0),BT=1,TextSize=11,FontFace=FNTM,TextStrokeTransparency=0.5})
            entry={gui=bb,label=lbl};espObjects[part]=entry
        end
        if entry.label.Text~=text then entry.label.Text=text end
        if entry.label.TextColor3~=color then entry.label.TextColor3=color end
    end
    if S.PlayerESP then
        for _,p in ipairs(Players:GetPlayers()) do
            if p~=LP and p.Character then add(p.Character:FindFirstChild("HumanoidRootPart"),p.DisplayName,COL.text) end
        end
    end
    if S.NPCESP then
        local folder=WS:FindFirstChild("NPCs")
        if folder then for _,npc in ipairs(folder:GetChildren()) do add(itemPart(npc),npc.Name,COL.warn) end end
    end
    if S.BreakableESP then
        for _,item in ipairs(CS:GetTagged("DamageToOpen")) do
            local part=itemPart(item)
            if part and (part.Position-myPos()).Magnitude<150 then add(part,"Breakable",COL.warn) end
        end
    end
    if S.CashESP then
        for _,item in ipairs(CS:GetTagged("Cash")) do add(itemPart(item),"$",COL.success) end
    end
    if S.LootESP then
        local folder=WS:FindFirstChild("Loot")
        if folder then for _,item in ipairs(folder:GetChildren()) do add(itemPart(item),item.Name,COL.success) end end
    end
    for part,entry in pairs(espObjects) do
        if not wanted[part] then entry.gui:Destroy();espObjects[part]=nil end
    end
end
every("esp",0.75,updateESP)
cleanup(function() table.clear(espObjects) end)

----------------------------------------------
-- FULLBRIGHT
----------------------------------------------
every("fullbright",0.25,function()
    if S.Fullbright then
        ownProperty(Lighting,"Ambient",C3(255,255,255),"lighting")
        ownProperty(Lighting,"Brightness",2,"lighting")
        ownProperty(Lighting,"ClockTime",12,"lighting")
    else restoreProperties("lighting") end
end)
----------------------------------------------
-- VEHICLE FEATURES
----------------------------------------------

-- Vehicle spec adapter is installed above. Fuel and health remain server-owned.
-- Engine assistance changes the local fuel check; it does not replenish server fuel.
local vehiclePreview={}
every("vehicle-preview",0.1,function()
    local vehicle=getVehicle()
    for value,record in pairs(vehiclePreview) do
        if not value.Parent or record.vehicle~=vehicle or not S[record.key] then
            if value.Parent and value.Value==record.written then value.Value=record.original end
            vehiclePreview[value]=nil
        end
    end
    if S.InfFuel then
        local hud=espParent:FindFirstChild("HudGui")
        for _,sectionName in ipairs({"Context","Events"}) do
        local context=hud and hud:FindFirstChild(sectionName)
        if context then
            for _,name in ipairs({"LowFuel","NoFuel"}) do
                local warning=context:FindFirstChild(name)
                if warning and warning:IsA("GuiObject") then
                    ownProperty(warning,"AutomaticSize",Enum.AutomaticSize.None,"fuel-warning")
                    ownProperty(warning,"ClipsDescendants",true,"fuel-warning")
                    ownProperty(warning,"Size",UDim2.fromOffset(0,0),"fuel-warning")
                    if warning:IsA("TextLabel") or warning:IsA("TextButton") then ownProperty(warning,"TextTransparency",1,"fuel-warning") end
                end
            end
        end
        end
    else restoreProperties("fuel-warning") end
    if not vehicle then return end
    for _,entry in ipairs({{"gasLevel","InfFuel",1}}) do
        if S[entry[2]] then
            local value=vehicle:FindFirstChild(entry[1])
            if value and value:IsA("NumberValue") then
                local record=vehiclePreview[value]
                if not record then record={original=value.Value,vehicle=vehicle,key=entry[2]};vehiclePreview[value]=record end
                if record.written and value.Value~=record.written then record.original=value.Value end
                local spec=Packages.Vehicle.GetSpec(vehicle)
                record.written=spec and spec.gasCapacity or math.max(record.original,entry[3])
                if value.Value~=record.written then value.Value=record.written end
            end
        end
    end
end)
cleanup(function()
    for value,record in pairs(vehiclePreview) do
        if value.Parent and value.Value==record.written then value.Value=record.original end
    end
    table.clear(vehiclePreview)
end)

-- ═══════════════════════════════════════════
--           UI TAB CONTENTS
-- ═══════════════════════════════════════════
----------------------------------------------

-- ===== COMBAT =====
do
    local f = tabFrames["Combat"]
    mkSection(f, "DEFENSE", 1)
    mkToggle(f, "God Mode", "GodMode", 2)
    mkToggle(f, "No Fall Damage", "NoFallDmg", 3)
    mkToggle(f, "Anti Ragdoll", "AntiRagdoll", 4)
    mkDivider(f, 7)
    mkSection(f, "OFFENSE", 8)
    mkToggle(f, "Kill Aura", "KillAura", 9)
    mkSlider(f, "Kill Aura Range", "KillAuraRange", 5, 500, 10)
    mkDivider(f, 11)
    mkSection(f, "AIM", 12)
    mkToggle(f, "Silent Aim", "SilentAim", 13,refreshAimCandidates)
    mkSlider(f, "FOV · pixels", "SilentAimFOV", 30, 2000, 14)
    mkToggle(f,"360° FOV","Aim360",16)
    mkToggle(f,"Also aim at unarmed NPCs","AimUnarmed",17,refreshAimCandidates)
    mkSlider(f,"Strength Multiplier","StrengthMult",1,10,18)
    mkToggle(f,"Triggerbot","Triggerbot",19,function(on)
        if on and (type(mouse1press)~="function" or type(mouse1release)~="function" or type(isrbxactive)~="function") then
            setState("Triggerbot",false)
            notify("Triggerbot needs mouse input and Roblox focus APIs in this executor.",4,"warn")
        end
        releaseTrigger();refreshAimCandidates();refreshEquippedWeapon()
    end)
    mkInfo(f,"Silent Aim: follows your FOV. Otherwise: crosshair only. Wallbang OFF requires visibility.",21)
    mkToggle(f, "Draw FOV Circle", "DrawFOV", 15)
end

-- ===== WEAPONS =====
do
    local f = tabFrames["Weapons"]
    mkSection(f, "GUN MODS", -10)
    mkToggle(f, "Infinite Ammo", "InfAmmo", -9, refreshEquippedWeapon)
    mkToggle(f, "Rapid Fire", "RapidFire", -8, refreshEquippedWeapon)
    mkSlider(f, "Fire Rate · RPM", "FireRate", 60, 1200, -7,scheduleWeaponRefresh)
    mkToggle(f, "Full Auto", "FullAuto", -6, refreshEquippedWeapon)
    mkToggle(f, "No Spread", "NoSpread", -5, refreshEquippedWeapon)
    mkToggle(f, "No Recoil", "NoRecoil", -4)
    mkToggle(f,"Wallbang · NPCs / heli","Wallbang",7,refreshAimCandidates)
    mkToggle(f,"RGB Weapon","RGBWeapon",8)
    mkSlider(f,"RGB Speed","RGBSpeed",1,5,9)
    mkToggle(f,"No Weapon Pushback","NoPush",10,refreshEquippedWeapon)
    mkToggle(f,"Multi-Pellet Shot","MultiPellet",11,refreshEquippedWeapon)
    mkSlider(f,"Pellets per Shot","PelletCount",1,5,12)
    mkToggle(f,"NPC Penetration","NPCPenetration",13,refreshEquippedWeapon)
    mkToggle(f,"Bullet Tracers","BulletTracers",4)
    mkToggle(f,"Rainbow Tracers","RainbowTracers",5)
    mkSlider(f,"Tracer Lifetime · sec","TracerLifetime",1,3,6)
    mkButton(f, "Apply Rate / Refresh Equipped Gun", -3, refreshEquippedWeapon)
    mkInfo(f, "Rate changes apply on equip. Original configs return when disabled.", -2)
    mkSection(f,"TRACER COLOR",14)
    local picker=mk("Frame",f,{Name="TracerColorPicker",Size=U(1,0,0,190),BC=COL.card,BorderSizePixel=0,LayoutOrder=15})
    local hue,saturation,value=C3(S.TracerR,S.TracerG,S.TracerB):ToHSV()
    local square=mk("TextButton",picker,{Position=U(0,14,0,14),Size=U(1,-70,0,128),Text="",BC=Color3.fromHSV(hue,1,1),BorderSizePixel=0,AutoButtonColor=false})
    local white=mk("Frame",square,{Size=U(1,0,1,0),BC=C3(255,255,255),BorderSizePixel=0})
    local wg=Instance.new("UIGradient");wg.Transparency=NumberSequence.new(0,1);wg.Parent=white
    local black=mk("Frame",square,{Size=U(1,0,1,0),BC=C3(0,0,0),BorderSizePixel=0})
    local bg=Instance.new("UIGradient");bg.Rotation=90;bg.Transparency=NumberSequence.new(1,0);bg.Parent=black
    local marker=mk("Frame",square,{AnchorPoint=Vector2.new(.5,.5),Size=U(0,8,0,8),BC=C3(255,255,255),BorderSizePixel=1,ZIndex=4})
    mkCorner(marker,8)
    local strip=mk("TextButton",picker,{Position=U(1,-42,0,14),Size=U(0,24,0,128),Text="",BC=C3(255,255,255),BorderSizePixel=0,AutoButtonColor=false})
    local hg=Instance.new("UIGradient");hg.Rotation=90
    local keys={};for i=0,6 do table.insert(keys,ColorSequenceKeypoint.new(i/6,Color3.fromHSV(i/6,1,1))) end
    hg.Color=ColorSequence.new(keys);hg.Parent=strip
    local hueMarker=mk("Frame",strip,{AnchorPoint=Vector2.new(0,.5),Size=U(1,0,0,3),BC=C3(255,255,255),BorderSizePixel=1,ZIndex=4})
    local swatch=mk("Frame",picker,{Position=U(0,14,0,154),Size=U(0,28,0,24),BC=C3(S.TracerR,S.TracerG,S.TracerB),BorderSizePixel=0})
    mkCorner(swatch,4)
    local hex=mk("TextBox",picker,{Position=U(0,54,0,150),Size=U(0,120,0,32),BC=COL.bg,Text="",TC=COL.text,TS=14,FontFace=FNTM,ClearTextOnFocus=false})
    mkCorner(hex,4)
    local function updateColor()
        local color=Color3.fromHSV(hue,saturation,value)
        S.TracerR=math.round(color.R*255);S.TracerG=math.round(color.G*255);S.TracerB=math.round(color.B*255)
        square.BackgroundColor3=Color3.fromHSV(hue,1,1)
        swatch.BackgroundColor3=color
        marker.Position=U(saturation,0,1-value,0);hueMarker.Position=U(0,0,hue,0)
        hex.Text=string.format("#%02X%02X%02X",S.TracerR,S.TracerG,S.TracerB)
    end
    local activePicker,activeInput
    local function moveColor(position)
        if not activePicker then return end
        local origin,size=activePicker.AbsolutePosition,activePicker.AbsoluteSize
        if size.X<=0 or size.Y<=0 then return end
        if activePicker==strip then hue=math.clamp((position.Y-origin.Y)/size.Y,0,1)
        else saturation=math.clamp((position.X-origin.X)/size.X,0,1);value=1-math.clamp((position.Y-origin.Y)/size.Y,0,1) end
        updateColor()
    end
    for _,surface in ipairs({square,strip}) do
        trackConnection(surface.InputBegan:Connect(function(input)
            if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
                activePicker=surface;activeInput=input;moveColor(input.Position)
            end
        end))
    end
    trackConnection(UIS.InputChanged:Connect(function(input)
        if activePicker and (input==activeInput or activeInput.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement) then moveColor(input.Position) end
    end))
    local function stopColor() activePicker=nil;activeInput=nil end
    trackConnection(UIS.InputEnded:Connect(function(input) if input==activeInput or input.UserInputType==Enum.UserInputType.MouseButton1 then stopColor() end end))
    trackConnection(UIS.WindowFocusReleased:Connect(stopColor))
    trackConnection(gui:GetPropertyChangedSignal("Enabled"):Connect(stopColor))
    trackConnection(f:GetPropertyChangedSignal("Visible"):Connect(stopColor))
    trackConnection(hex.FocusLost:Connect(function()
        local code=hex.Text:match("^#?(%x%x%x%x%x%x)$")
        if code then
            local color=C3(tonumber(code:sub(1,2),16),tonumber(code:sub(3,4),16),tonumber(code:sub(5,6),16))
            hue,saturation,value=color:ToHSV()
        end
        updateColor()
    end))
    cleanup(stopColor);updateColor()
    mkInfo(f,"Disable Rainbow Tracers to use your chosen color.",19)

end

-- ===== MOVEMENT =====
do
    local f = tabFrames["Movement"]
    mkSection(f, "SPEED", 1)
    mkToggle(f, "Speed Hack", "Speed", 2)
    mkSlider(f, "Walk Speed", "SpeedVal", 16, 200, 3)
    mkDivider(f, 4)
    mkSection(f, "ABILITIES", 5)
    mkToggle(f, "Infinite Jump", "InfJump", 6)
    mkToggle(f, "Noclip", "Noclip", 7)
    mkToggle(f, "Fly", "Fly", 8)
    mkSlider(f, "Fly Speed", "FlySpeed", 20, 300, 9)
    mkDivider(f, 10)
    mkDivider(f, 13)
    mkSection(f, "MULTIPLIERS", 14)
    mkSlider(f, "Sprint Multiplier", "SprintMult", 1, 10, 15)
end

-- ===== AUTOFARM =====
do
    local f=tabFrames["Autofarm"]
    mkInfo(f,"Still in development",1)
end

-- ===== VISUALS =====
do
    local f = tabFrames["Visuals"]
    mkSection(f,"CAMERA",-2)
    mkToggle(f,"Third Person","ThirdPerson",-1,applyThirdPerson)
    mkSection(f, "ESP", 1)
    mkToggle(f, "Player ESP", "PlayerESP", 2)
    mkToggle(f, "NPC ESP", "NPCESP", 3)
    mkToggle(f, "Breakable ESP", "BreakableESP", 4)
    mkToggle(f, "Loot ESP", "LootESP", 5)
    mkToggle(f, "Cash ESP", "CashESP", 6)
    mkDivider(f, 7)
    mkSection(f, "WORLD", 8)
    mkToggle(f, "Fullbright", "Fullbright", 9)
    mkSection(f, "WEATHER • LOCAL VIEW", 10)
    for i,preset in ipairs({"Clear","Rain","Thunder","Tornado"}) do
        mkButton(f,preset.." atmosphere",10+i,function() setWeather(preset) end)
    end
    mkButton(f,"Follow server weather",15,function() setWeather(nil) end)
    mkInfo(f,"Weather transitions take up to 10 seconds. Tornado atmosphere does not spawn a tornado.",16)
end

-- ===== VEHICLE =====
do
    local f = tabFrames["Vehicle"]
    mkSection(f, "PERFORMANCE", 1)
    mkToggle(f, "Vehicle Speed", "VehicleSpeed", 2)
    mkSlider(f, "Maximum Speed · km/h", "VehicleSpeedVal", 30, 500, 3)
    mkToggle(f, "Acceleration Boost", "VehicleAcceleration", 4)
    mkSlider(f, "Acceleration Multiplier", "VehicleAccelerationVal", 1, 8, 5)
    mkDivider(f, 4)
    mkSection(f, "DURABILITY", 5)
    mkToggle(f, "Infinite Fuel", "InfFuel", 6)
    mkToggle(f, "Vehicle damage filter (local)", "VehicleGodMode", 7)
    mkDivider(f, 8)
    mkSection(f, "ACTIONS", 9)
    mkButton(f, "Flip Vehicle", 11, function()
        local v = getVehicle()
        if v then
            pcall(function()
                local chassis = v:FindFirstChild("system") and v.system:FindFirstChild("chassis")
                if chassis then
                    local _,yaw=chassis.CFrame:ToOrientation()
                    v:PivotTo(CFrame.new(v:GetPivot().Position+V3(0,3,0))*CFrame.Angles(0,yaw,0))
                    chassis.AssemblyAngularVelocity=V3(0,0,0)
                end
            end)
            notify("Vehicle flipped", 2, "info")
        end
    end)
    mkButton(f, "Exit Vehicle", 12, function()
        local ok=guardedCall("EXIT",FC.ControlVehicle.Eject_event)
        notify(ok and "Exit requested" or "Exit failed",2,"info")
    end)
    mkButton(f, "Burst All Tires", 13, function()
        local v = getVehicle()
        if v then
            pcall(function()
                FC.FlatTireVehicle.burstTire(v, "fl")
                FC.FlatTireVehicle.burstTire(v, "fr")
                FC.FlatTireVehicle.burstTire(v, "rl")
                FC.FlatTireVehicle.burstTire(v, "rr")
            end)
            notify("Tire requests sent; result depends on server", 2, "info")
        end
    end)
    mkInfo(f, "Keeps the local engine and fuel gauge full; normal throttle and brakes remain active.", 14)
    mkInfo(f, "Restores stock settings when disabled or unloaded.", 15)
end

-- ===== STARS =====
do
    local f=tabFrames["Stars"]
    local gs=Rep:FindFirstChild("GameState")
    local stars=gs and gs:FindFirstChild("Stars")
    mkSection(f,"WANTED LEVEL",1)
    local current=mk("TextLabel",f,{Size=U(1,0,0,32),BT=1,Text="Current stars: —",TC=COL.text,TS=15,FontFace=FNTM,LayoutOrder=2})
    local function refresh() current.Text="Current stars: "..(stars and string.format("%.2f",stars.Value) or "unavailable") end
    refresh()
    if stars then trackConnection(stars.Changed:Connect(refresh)) end
    mkSlider(f,"Target Stars","WantedTarget",0,5,3)
    mkButton(f,"Apply Target",4,function()
        if not stars then notify("Wanted level unavailable",3,"warn");return end
        if S.WantedActive then return end
        if S.WantedTarget<stars.Value then notify("This control only increases the server wanted level",3,"info");return end
        local target=S.WantedTarget
        S.WantedActive=true
        task.spawn(function()
            local deadline=os.clock()+20
            local sent=0
            if target==5 then
                for _,crime in ipairs({"crossingBorder1","crossingBorder2","crossingBorder3"}) do
                    if not S.WantedActive or stars.Value>=target then break end
                    guardedCall("WANTED",FC.Crimes.ClientCommit,crime)
                end
                if not waitActive(.3,function() return S.WantedActive end) then S.WantedActive=false;return end
            end
            local unchanged=0
            while Runtime.active and S.WantedActive and stars.Parent and stars.Value<target and os.clock()<deadline and unchanged<8 and sent<200 do
                local before=stars.Value
                local count=math.clamp(math.ceil((target-stars.Value)/.019),1,5)
                local ok=true
                for _=1,count do
                    if not S.WantedActive or stars.Value>=target then break end
                    ok=guardedCall("WANTED",FC.Crimes.ClientCommit,"murder");sent+=1
                    if not ok then break end
                end
                if not ok then break end
                if not waitActive(.2,function() return S.WantedActive end) then break end
                unchanged=stars.Value>before and 0 or unchanged+1
            end
            S.WantedActive=false
            if Runtime.active then notify("Server wanted level: "..string.format("%.2f",stars.Value),3,"info") end
        end)
    end)
    mkButton(f,"Stop",5,function() S.WantedActive=false end)
end

-- ===== SETTINGS =====
do
    local f=tabFrames["Settings"]
    mkSection(f,"HUB",1)
    mkInfo(f,"Astra X",2)
    mkInfo(f,"made by @1vm5 and @celexsource",3)
    mkInfo(f,"RightShift to show or hide the menu.",4)
    mkButton(f,"Skip Tutorial",5,function()
        local ok=guardedCall("TUTORIAL",FC.TutorialClient.Cancel_event)
        notify(ok and "fuck the tutorial" or "it didnt work pls report it to the discord in the settings tab",3,ok and "success" or "warn")
    end)
    mkInfo(f,"Dismisses tutorial instructions and the arrow",6)
    mkButton(f,"Join Discord",7,function()
        local copy=setclipboard or toclipboard
        if type(copy)=="function" and pcall(copy,"https://discord.gg/39m68CvZYu") then
            notify("Discord invite copied! Paste it in your browser.",3,"success")
        else
            notify("Discord: discord.gg/39m68CvZYu",4,"info")
        end
    end)
    mkInfo(f,"Found a bug? Report it with the Join Discord button above.",8)
end

----------------------------------------------
-- SELECT FIRST TAB
----------------------------------------------
do
    local name = "Combat"
    activeTab = name
    tabButtons[name].BackgroundTransparency = 0.85
    tabButtons[name].BackgroundColor3 = COL.accent
    tabButtons[name].TextColor3 = COL.text
    tabFrames[name].Visible = true
end

----------------------------------------------
-- LOADED
notify("Astra X loaded",3,"success")
task.delay(.5,function()
    if FC.Phone and type(FC.Phone.NewMessage_event)=="function" then
        guardedCall("PHONE",FC.Phone.NewMessage_event,"Bro will now pull all girls because he executed ASTRA X, what an amazing choice :sob:")
        guardedCall("PHONE",FC.Phone.NewMessage_event,"Found a bug ? report it using the join discord button in the settings tab!")
    end
end)
dbg("SYS","Lifecycle-managed build; game place version "..game.PlaceVersion)

-- Read-only lifecycle diagnostics and explicit control entry point for testing.
local diagnostics=Instance.new("BindableFunction")
diagnostics.Name="AstraDiagnostics";diagnostics.Parent=gui
diagnostics.OnInvoke=function()
    local connections,tasks,tweens=0,0,0
    for c in pairs(Runtime.connections) do if c.Connected then connections+=1 end end
    for _ in pairs(Runtime.tasks) do tasks+=1 end
    for _ in pairs(Runtime.tweens) do tweens+=1 end
    return {active=Runtime.active,connections=connections,tasks=tasks,tweens=tweens,
        errors=Runtime.errors,farm="disabled",triggerStatus=triggerStatus,triggerStarts=triggerStarts,triggerBusy=triggerBusy,triggerBound=triggerBinding~=nil,pickupRayCorrections=pickupRayCorrections,aimCandidates=#aimCandidates,lastAimTarget=lastAimTarget and lastAimTarget.Parent and lastAimTarget.Parent.Name or nil,state=table.clone(S),log=table.clone(debugLog)}
end
local control=Instance.new("BindableFunction");control.Name="AstraControl";control.Parent=gui
control.OnInvoke=function(key,value)
    if type(value)=="number" and value==value and sliderSetters[key] then sliderSetters[key](value);return S[key] end
    assert(type(value)=="boolean" and featureSetters[key],"Unknown feature")
    featureSetters[key](value)
    return S[key]
end
cleanup(function() diagnostics.OnInvoke=nil;control.OnInvoke=nil end)

end
local bootOk,bootError=xpcall(boot,debug.traceback)
if not bootOk then dispose();error(bootError) end