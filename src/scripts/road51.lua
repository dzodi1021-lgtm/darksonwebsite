--[[
	ASTRA X - Road 51  (v2)
	Road to Area 51 - placeId 115862955981341

	Everything below was read from the live client:
	  Vehicle   workspace.R51Vehicles.RV  (Health, Fuel, Mile, Speed, Driver)
	  Seat      RV.Cab.DriverSeat (Seat) + DrivePrompt, then DriveInput:FireServer(fwd, steer, boost)
	  Fuel      RV.Exterior.FuelCap.FuelPrompt, needs a tool with Kind = "GasCan"
	  Repair    Road51.Remotes.RepairRV:InvokeServer()
	  Upgrade   Road51.Remotes.WorkbenchBuild:InvokeServer(id), ids from Road51.Upgrades
	  Grab      Road51.Remotes.GrabReq:FireServer(model) - the item is pulled in front of you
	  Stash     Road51.Remotes.PackStash:FireServer()
	  Sell      SellOpen -> counterId, SellPack:InvokeServer(counterId, "all")
	  Class     ReplicatedStorage.Remotes.ClassEquip:FireServer(name)
	  Truck     ReplicatedStorage.Remotes.TruckEquip:FireServer(id)
	  Heal      Road51.Remotes.SupplyUse:FireServer(tool)
	  Aim       Road51.RVBullets.aimCast(origin, dir, params) is the ray the guns fire through.
	            Replacing that field redirects every shot. This is the silent aim.
	  Guns      the equipped gun lives in a table with Ammo/ControllerData/Mouse,
	            found with filtergc and used for rapid fire and shot detection.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = workspace

local plr = Players.LocalPlayer
local RS = ReplicatedStorage
local R51 = RS:WaitForChild("Road51", 30)
local Remotes = R51 and R51:WaitForChild("Remotes", 30)
local SharedRemotes = RS:WaitForChild("Remotes", 30)

local GEN_KEY = "R51MenuGen"
local myGen = (getgenv()[GEN_KEY] or 0) + 1
getgenv()[GEN_KEY] = myGen

local function alive()
	return getgenv()[GEN_KEY] == myGen
end

if type(getgenv().R51MenuCleanup) == "function" then
	pcall(getgenv().R51MenuCleanup)
end

local function log(fmt, ...)
	if not alive() then return end
	local ok, msg = pcall(string.format, fmt, ...)
	print("[R51] " .. (ok and msg or tostring(fmt)))
end

local warned = {}
local function warnOnce(key, fmt, ...)
	if warned[key] then return end
	warned[key] = true
	log(fmt, ...)
end

-- ============================================================
-- remotes
-- ============================================================

local function remoteOf(name)
	local r = Remotes and Remotes:FindFirstChild(name)
	if not r and SharedRemotes then r = SharedRemotes:FindFirstChild(name) end
	return r
end

local function fire(name, ...)
	local r = remoteOf(name)
	if not r or (not r:IsA("RemoteEvent") and not r:IsA("UnreliableRemoteEvent")) then return false end
	return (pcall(r.FireServer, r, ...))
end

local function invoke(name, ...)
	local r = remoteOf(name)
	if not r or not r:IsA("RemoteFunction") then return nil end
	local ok, res = pcall(r.InvokeServer, r, ...)
	if not ok then return nil end
	return res
end

-- ============================================================
-- state
-- ============================================================

local S = {
	autoDrive = false,
	boost = false,
	boostMinFuel = 25,

	autoRepair = false,
	repairBelow = 60,
	autoRefuel = false,
	refuelBelow = 30,
	autoBuyGas = false,
	autoUpgrade = false,

	autoGrab = false,
	stowAfter = false,
	grabReach = 16,
	autoSell = false,
	waitFull = false,

	silentAim = false,
	silentRange = 250,
	silentVisible = true,
	silentHead = true,
	showFov = false,
	fov = 120,

	rapidFire = false,
	rapidMult = 2,
	tracers = true,
	tracerR = 120,
	tracerG = 220,
	tracerB = 255,
	tracerLife = 0.35,
	tracerThick = 2,
	_tracerIndex = 0,

	killAura = false,
	auraRange = 18,
	bossWeak = false,

	autoHeal = false,
	healBelow = 50,
	autoRevive = false,
	autoRespawn = false,
	autoCrewRevive = false,

	autoTruck = false,
	buyTrucks = false,
	equipBest = false,
	autoClass = false,
	classChoice = "None",

	espPlayers = false,
	espEnemies = false,
	espLoot = false,
	espShops = false,
	espNames = true,
	espHealth = true,
	espMax = 500,

	fly = false,
	flySpeed = 60,
	noclip = false,
	walkSpeed = 16,
	infJump = false,
	instantInteract = false,
	fullbright = false,
	infiniteAmmo = false,
}

-- ============================================================
-- small helpers
-- ============================================================

local function character()
	return plr.Character
end

local function humanoid()
	local c = character()
	return c and c:FindFirstChildOfClass("Humanoid")
end

local function root()
	local c = character()
	return c and c:FindFirstChild("HumanoidRootPart")
end

local function charPos()
	local r = root()
	return r and r.Position or Vector3.new(0, 0, 0)
end

local function camera()
	return Workspace.CurrentCamera
end

local function num(v, fallback)
	v = tonumber(v)
	if v == nil then return fallback end
	return v
end

local function pivotOf(inst)
	if not inst then return nil end
	if inst:IsA("BasePart") then return inst.Position end
	local ok, p = pcall(function() return inst:GetPivot().Position end)
	if ok and p then return p end
	local ok2, cf = pcall(function() return inst:GetBoundingBox() end)
	return ok2 and cf and cf.Position or nil
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function kindOf(inst)
	return inst and inst:GetAttribute("Kind")
end

-- ============================================================
-- truck
-- ============================================================

local function truck()
	local folder = Workspace:FindFirstChild("R51Vehicles")
	if not folder then return nil end
	return folder:FindFirstChild("RV") or folder:FindFirstChildWhichIsA("Model")
end

local function driverSeat(t)
	if not t then return nil end
	local s = t:FindFirstChild("DriverSeat", true)
	if s and s:IsA("BasePart") then return s end
	return nil
end

local function isDriving(t)
	t = t or truck()
	local seat = driverSeat(t)
	local hum = humanoid()
	if not (t and seat and hum) then return false end
	return seat.Occupant == hum and num(t:GetAttribute("Driver"), 0) == plr.UserId
end

local function enterTruck(t)
	t = t or truck()
	if not t then return false end
	if isDriving(t) then return true end
	local seat = driverSeat(t)
	local hum = humanoid()
	local r = root()
	if not (seat and hum and r) then return false end

	pcall(function() r.CFrame = seat.CFrame + Vector3.new(0, 4, 0) end)
	task.wait(0.1)
	local board = t:FindFirstChild("BoardPrompt", true)
	if board then pcall(fireproximityprompt, board) end
	task.wait(0.12)
	pcall(function() seat:Sit(hum) end)
	task.wait(0.25)
	local drive = t:FindFirstChild("DrivePrompt", true)
	if drive then pcall(fireproximityprompt, drive) end
	task.wait(0.3)
	return isDriving(t)
end

local surfaceCache = { t = 0, list = {} }

local function roadSurfaces()
	if os.clock() - surfaceCache.t < 0.75 then return surfaceCache.list end
	surfaceCache.t = os.clock()
	local list = {}
	local mesh = Workspace:FindFirstChild("R51RoadMesh")
	if mesh then
		for _, d in ipairs(mesh:GetChildren()) do
			if d:IsA("BasePart") and d.Name == "Surface" then list[#list + 1] = d end
		end
	end
	surfaceCache.list = list
	return list
end

local function roadTarget(fwd, pos)
	local best, bestScore
	for _, part in ipairs(roadSurfaces()) do
		local c = part.Position
		local rel = Vector3.new(c.X - pos.X, 0, c.Z - pos.Z)
		local dist = rel.Magnitude
		if dist > 25 and dist < 1400 then
			local dot = fwd:Dot(rel.Unit)
			if dot > -0.15 then
				local score = dist - dot * 420
				if not bestScore or score < bestScore then best, bestScore = c, score end
			end
		end
	end
	return best
end

local stuckSince

local function driveStep()
	local t = truck()
	if not t then return end
	if not isDriving(t) and not enterTruck(t) then
		warnOnce("enter", "could not board the truck")
		return
	end
	local r = root()
	if not r then return end

	local pos = t:GetPivot().Position
	local fwd = flat(t:GetPivot().LookVector)
	if fwd.Magnitude < 0.1 then fwd = flat(r.CFrame.LookVector) end
	if fwd.Magnitude < 0.1 then fwd = Vector3.new(0, 0, -1) end
	fwd = fwd.Unit

	local target = roadTarget(fwd, pos)
	local steer, throttle = 0, 1

	if target then
		local dirTo = flat(target - pos)
		if dirTo.Magnitude > 1 then
			dirTo = dirTo.Unit
			local right = fwd:Cross(Vector3.new(0, 1, 0))
			local angle = math.atan2(dirTo:Dot(right), dirTo:Dot(fwd))
			steer = math.clamp(angle / (math.pi / 5), -1, 1)
			if math.abs(angle) > 1.1 then
				throttle = 0.35
			elseif math.abs(angle) > 0.6 then
				throttle = 0.7
			end
		end
	end

	local speed = num(t:GetAttribute("Speed"), 0)
	local now = os.clock()
	if throttle > 0 and speed < 1 then
		stuckSince = stuckSince or now
		if now - stuckSince > 2.5 then
			throttle, steer = -1, -steer
			if now - stuckSince > 4.0 then stuckSince = nil end
		end
	else
		stuckSince = nil
	end

	local fuel = num(t:GetAttribute("Fuel"), 0)
	local boost = S.boost and fuel > num(S.boostMinFuel, 0)
	fire("DriveInput", throttle, steer, boost)
end

-- ============================================================
-- maintenance
-- ============================================================

local function heldTool(kinds)
	local c = character()
	local function scan(container)
		if not container then return nil end
		for _, inst in ipairs(container:GetChildren()) do
			if inst:IsA("Tool") and kinds[kindOf(inst) or ""] then return inst end
		end
		return nil
	end
	return scan(c) or scan(plr:FindFirstChild("Backpack"))
end

local function equipTool(tool)
	local c = character()
	local hum = humanoid()
	if not (tool and c and hum) then return false end
	if tool.Parent == c then return true end
	pcall(function() hum:EquipTool(tool) end)
	if tool.Parent ~= c then pcall(function() tool.Parent = c end) end
	task.wait(0.15)
	return tool.Parent == c
end

local function pourFuel(t)
	local can = heldTool({ GasCan = true, Biofuel = true })
	if not can then return false end
	if not equipTool(can) then return false end
	local cap = t:FindFirstChild("FuelPrompt", true)
	if cap then pcall(fireproximityprompt, cap) end
	fire("SupplyUse", can, camera() and camera().CFrame.LookVector or Vector3.new(0, 0, -1))
	return true
end

local function repairTruck(t)
	local before = num(t:GetAttribute("Health"), 0)
	local kit = heldTool({ RepairKit = true })
	if kit then equipTool(kit) end
	invoke("RepairRV")
	task.wait(0.35)
	return num(t:GetAttribute("Health"), before) > before
end

local UpgradesMod
do
	local m = R51 and R51:FindFirstChild("Upgrades")
	if m then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then UpgradesMod = res end
	end
end

local upgradeTried = {}

local function tryUpgrade(t)
	local list = UpgradesMod and UpgradesMod.list
	if type(list) ~= "table" then return end
	local scrap = num(plr:GetAttribute("R51Scrap"), 0)
	local bench = t:FindFirstChild("BenchPrompt", true)
	local best
	for _, u in ipairs(list) do
		local id = u.id
		local cost = num(u.cost, 0)
		if id and not upgradeTried[id] and cost > 0 and cost <= scrap then
			if not best or cost > num(best.cost, 0) then best = u end
		end
	end
	if not best then return end
	if bench then pcall(fireproximityprompt, bench) end
	local res = invoke("WorkbenchBuild", best.id)
	log("upgrade %s -> %s", tostring(best.id), tostring(res))
	if res == nil or res == false then upgradeTried[best.id] = true end
end

local function nearPrompt(predicate, maxDist)
	local lp = charPos()
	local best, bestDist
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("ProximityPrompt") and d.Enabled and predicate(d) then
			local p = pivotOf(d.Parent)
			if p then
				local dist = (p - lp).Magnitude
				if dist <= maxDist and (not bestDist or dist < bestDist) then
					best, bestDist = d, dist
				end
			end
		end
	end
	return best, bestDist
end

local function buyGas(t)
	local prompt = nearPrompt(function(d)
		local n = (d.ActionText .. " " .. d.ObjectText .. " " .. d:GetFullName()):lower()
		return n:find("gas") or n:find("fuel") or n:find("pump")
	end, 60)
	if prompt then
		pcall(fireproximityprompt, prompt)
		return true
	end
	if t then
		local sid = t:GetAttribute("StationId") or t:GetAttribute("Id")
		if sid then
			invoke("ShopBuy", sid, "GasCan", 1)
			return true
		end
	end
	return false
end

-- ============================================================
-- loot
-- ============================================================

local function grabTargets(filterKind)
	local list = {}
	for _, inst in ipairs(CollectionService:GetTagged("R51Grab")) do
		if inst:IsDescendantOf(Workspace) and inst.PrimaryPart then
			local kind = kindOf(inst)
			if not filterKind or (kind and kind:find(filterKind)) then
				list[#list + 1] = inst
			end
		end
	end
	return list
end

-- no teleporting: the grab itself pulls the item to the hands,
-- so reach is the only thing that decides what gets taken.
local function tryGrab(reach)
	local lp = charPos()
	local best, bestDist
	for _, inst in ipairs(grabTargets()) do
		local p = inst.PrimaryPart.Position
		local d = (p - lp).Magnitude
		if d <= reach and (not bestDist or d < bestDist) then
			best, bestDist = inst, d
		end
	end
	if not best then return false end
	fire("GrabReq", best)
	return true
end

local counterId

do
	local ev = remoteOf("SellOpen")
	if ev and ev:IsA("RemoteEvent") then
		ev.OnClientEvent:Connect(function(id)
			if type(id) == "number" then counterId = id end
		end)
	end
end

local function packCount()
	return num(plr:GetAttribute("PackCount"), 0)
end

local function packFull()
	local max = num(plr:GetAttribute("PackMax"), 0)
	return max > 0 and packCount() >= max
end

local function trySell()
	if packCount() <= 0 then return false end
	if S.waitFull and not packFull() then return false end
	if not counterId then
		local p = nearPrompt(function(d)
			local n = (d.ActionText .. " " .. d:GetFullName()):lower()
			return n:find("sell") or n:find("trade")
		end, 40)
		if p then pcall(fireproximityprompt, p) end
	end
	if not counterId then return false end
	local res = invoke("SellPack", counterId, "all")
	return res ~= nil and res ~= false
end

-- ============================================================
-- entities
-- ============================================================

local function enemyFolders()
	local list = { Workspace:FindFirstChild("R51Enemies") }
	local ents = Workspace:FindFirstChild("Entities")
	if ents then
		local creatures = ents:FindFirstChild("Creatures")
		if creatures then list[#list + 1] = creatures end
	end
	return list
end

local function isEnemy(model)
	if not (model and model.Parent) then return false end
	if model:IsA("Player") then return false end
	if model.Parent and model.Parent.Name == "R51Allies" then return false end
	local name = model.Name:lower()
	if name:find("survivor") or name:find("crew") or name:find("ally") then return false end
	local dt = model:GetAttribute("DamageableType")
	if dt == "Townsfolk" or dt == "TownsfolkFriendly" or dt == "Survivor" then return false end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then return true end
	return dt ~= nil and model.PrimaryPart ~= nil
end

local enemyCache = { t = 0, list = {} }

local function enemies()
	if os.clock() - enemyCache.t < 0.2 then return enemyCache.list end
	enemyCache.t = os.clock()
	local list, seen = {}, {}
	for _, folder in ipairs(enemyFolders()) do
		if folder then
			for _, m in ipairs(folder:GetChildren()) do
				if isEnemy(m) and not seen[m] then
					seen[m] = true
					list[#list + 1] = m
				end
			end
		end
	end
	enemyCache.list = list
	return list
end

local function aimPart(model, head)
	if head and S.bossWeak then
		local wp = model:GetAttribute("WeakParts")
		if type(wp) == "string" then
			for name in wp:gmatch("[^,%s]+") do
				local part = model:FindFirstChild(name, true)
				if part and part:IsA("BasePart") then return part end
			end
		end
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("BasePart") and (d.Name:lower():find("weak") or d:GetAttribute("WeakSpot")) then
				return d
			end
		end
	end
	if head then
		local h = model:FindFirstChild("Head")
		if h and h:IsA("BasePart") then return h end
	end
	for _, name in ipairs({ "UpperTorso", "Torso", "HumanoidRootPart" }) do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then return part end
	end
	return model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
end

local function visible(point)
	local cam = camera()
	if not cam then return false end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local c = character()
	params.FilterDescendantsInstances = c and { cam, c } or { cam }
	local hit = Workspace:Raycast(cam.CFrame.Position, point - cam.CFrame.Position, params)
	return hit == nil
end

local function bestTarget(range, requireVisible, useFov)
	local cam = camera()
	if not cam then return nil end
	local origin = cam.CFrame.Position
	local fwd = cam.CFrame.LookVector
	local halfFov = useFov and math.rad(math.clamp(num(S.fov, 120), 5, 360)) / 2 or math.pi
	local best, bestScore
	for _, model in ipairs(enemies()) do
		local part = aimPart(model, true)
		if part then
			local p = part.Position
			local rel = p - origin
			local dist = rel.Magnitude
			if dist > 0.5 and dist <= range then
				local angle = math.acos(math.clamp(fwd:Dot(rel.Unit), -1, 1))
				if angle <= halfFov and (not requireVisible or visible(p)) then
					local score = dist * (1 + angle * 2)
					if not bestScore or score < bestScore then
						best = { model = model, part = part, pos = p, dist = dist }
						bestScore = score
					end
				end
			end
		end
	end
	return best
end

-- ============================================================
-- guns: silent aim, rapid fire, tracers
-- ============================================================

local RVBullets
do
	local m = R51 and R51:FindFirstChild("RVBullets")
	if m then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then RVBullets = res end
	end
end

local originalAimCast = RVBullets and RVBullets.aimCast
local lastAimHit = nil

-- Every gun reads its shot direction through this one function.
-- Redirect it and the shot goes where we want while the camera stays put.
if RVBullets then
	RVBullets.aimCast = function(origin, direction, params)
		local target
		if S.silentAim then
			target = bestTarget(num(S.silentRange, 250), S.silentVisible, true)
		elseif S.killAura then
			target = bestTarget(num(S.auraRange, 18), false, false)
		end
		if target then
			local aimDir = target.pos - origin
			if aimDir.Magnitude > 0.5 then
				local res = Workspace:Raycast(origin, aimDir.Unit * (aimDir.Magnitude + 60), params or RaycastParams.new())
				lastAimHit = target.pos
				return res
			end
		end
		lastAimHit = nil
		return Workspace:Raycast(origin, direction, params or RaycastParams.new())
	end
end

-- the equipped gun controller, found through the heap once and cached
local gunCache = { t = 0, ctrl = nil }

local function equippedGun()
	if gunCache.ctrl and gunCache.ctrl.IsEquipped then return gunCache.ctrl end
	if os.clock() - gunCache.t < 1 then return gunCache.ctrl end
	gunCache.t = os.clock()
	local scan = filtergc :: any
	local ok, list = pcall(function()
		return scan("table", { Keys = { "Ammo", "ControllerData", "Mouse" } }, false)
	end)
	if not ok or type(list) ~= "table" then return nil end
	local found
	for _, v in ipairs(list) do
		if v.IsEquipped and not v.IsObserver then found = v end
	end
	gunCache.ctrl = found
	return found
end

-- The game stores each weapon's real fire interval in
-- Data.Timers.Cooldowns.Activate. Rapid fire divides that number; it never
-- zeroes it, so a revolver cannot empty its cylinder in one frame.
local function baseCooldown(c)
	local cd = c and c.Data and c.Data.Timers and c.Data.Timers.Cooldowns
	local v = cd and cd.Activate
	if type(v) == "number" and v > 0 then return v end
	return 0.2
end

local function rapidStep()
	local c = equippedGun()
	if not c then return end
	local base = baseCooldown(c)
	local want = base
	if S.rapidFire then
		local mult = math.clamp(num(S.rapidMult, 2), 1, 10)
		want = math.max(base / mult, 0.03)
	end
	local current = num(c.ActivationCooldown, base)
	if math.abs(current - want) > 0.0005 then
		pcall(function() c.ActivationCooldown = want end)
	end
end

-- tracers ---------------------------------------------------

local tracerPool = {}
local tracers = {}

local function tracerObject()
	S._tracerIndex = (S._tracerIndex % 48) + 1
	local t = tracerPool[S._tracerIndex]
	if not t then
		t = Drawing.new("Line")
		t.Thickness = 2
		t.Transparency = 1
		tracerPool[S._tracerIndex] = t
	end
	return t
end

local function muzzlePosition()
	local c = character()
	if c then
		local tool = c:FindFirstChildWhichIsA("Tool")
		if tool then
			local h = tool:FindFirstChild("Handle")
			if h and h:IsA("BasePart") then return h.Position end
		end
	end
	local cam = camera()
	if not cam then return charPos() end
	return (cam.CFrame * CFrame.new(0.3, -0.4, -1)).Position
end

local function addTracer(from, to)
	if not S.tracers then return end
	local l = tracerObject()
	l.From = Vector2.new()
	l.Color = Color3.fromRGB(num(S.tracerR, 120), num(S.tracerG, 220), num(S.tracerB, 255))
	l.Thickness = num(S.tracerThick, 2)
	l.Transparency = 1
	l.Visible = true
	tracers[#tracers + 1] = { line = l, from = from, to = to, born = os.clock(), life = num(S.tracerLife, 0.35) }
end

local function tracerStep()
	local cam = camera()
	if not cam then return end
	local i = 1
	while i <= #tracers do
		local t = tracers[i]
		local age = os.clock() - t.born
		if age > t.life then
			t.line.Visible = false
			table.remove(tracers, i)
		else
			local a, onA = cam:WorldToViewportPoint(t.from)
			local b, onB = cam:WorldToViewportPoint(t.to)
			if onA and onB and a.Z > 0 and b.Z > 0 then
				t.line.From = Vector2.new(a.X, a.Y)
				t.line.To = Vector2.new(b.X, b.Y)
				t.line.Transparency = math.clamp(1 - (age / t.life), 0, 1)
				t.line.Visible = true
			else
				t.line.Visible = false
			end
			i = i + 1
		end
	end
end

local lastClip

local function shotStep()
	local c = equippedGun()
	local clip = c and c.Ammo and c.Ammo.Clip
	if clip and lastClip and clip < lastClip then
		local cam = camera()
		local from = muzzlePosition()
		local to = lastAimHit
		if not to and cam then
			local hit = Workspace:Raycast(cam.CFrame.Position, cam.CFrame.LookVector * 600)
			to = hit and hit.Position or (cam.CFrame.Position + cam.CFrame.LookVector * 600)
		end
		if to then addTracer(from, to) end
	end
	lastClip = clip
end

local function killAuraMelee()
	if not S.killAura then return end
	local c = character()
	local tool = c and c:FindFirstChildWhichIsA("Tool")
	if not tool then return end
	local lp = charPos()
	for _, model in ipairs(enemies()) do
		local p = pivotOf(model)
		if p and (p - lp).Magnitude <= num(S.auraRange, 18) then
			pcall(function() tool:Activate() end)
			return
		end
	end
end

local fovCircle = Drawing.new("Circle")

local function fovStep()
	local cam = camera()
	if not (cam and S.showFov) then
		fovCircle.Visible = false
		return
	end
	local vp = cam.ViewportSize
	local r = (vp.Y / 2) * math.tan(math.rad(math.clamp(num(S.fov, 120), 5, 360) / 2)) / math.tan(math.rad(cam.FieldOfView / 2))
	fovCircle.Color = Color3.fromRGB(255, 255, 255)
	fovCircle.Thickness = 1
	fovCircle.Transparency = 0.7
	fovCircle.Position = Vector2.new(vp.X / 2, vp.Y / 2)
	fovCircle.Radius = math.clamp(r, 8, math.max(vp.X, vp.Y))
	fovCircle.Visible = true
end

-- ============================================================
-- survival
-- ============================================================

local healKinds = { FirstAid = true, Medkit = true, Bandage = true, SurgeInjector = true, HealthKit = true }

local function tryHeal()
	local hum = humanoid()
	if not hum or hum.Health <= 0 then return false end
	if (hum.Health / math.max(hum.MaxHealth, 1)) * 100 >= num(S.healBelow, 50) then return false end
	local tool = heldTool(healKinds)
	if not tool then return false end
	equipTool(tool)
	task.wait(0.1)
	fire("SupplyUse", tool, camera() and camera().CFrame.LookVector or Vector3.new(0, 0, -1))
	pcall(function() tool:Activate() end)
	return true
end

local function tryCrewRevive()
	local p = nearPrompt(function(d)
		local n = (d.ActionText .. " " .. d:GetFullName()):lower()
		return n:find("revive") or n:find("heal")
	end, 16)
	if p then
		pcall(fireproximityprompt, p)
		return true
	end
	return false
end

local function clickRespawn()
	local gui = plr:FindFirstChild("PlayerGui")
	if not gui then return false end
	for _, d in ipairs(gui:GetDescendants()) do
		if d:IsA("GuiButton") and d.Visible then
			local label = ""
			pcall(function() label = tostring(d.Text or "") end)
			local n = (d.Name .. " " .. label):lower()
			if n:find("respawn") or n:find("redeploy") then
				pcall(function() d:Activate() end)
				return true
			end
		end
	end
	return false
end

-- ============================================================
-- garage
-- ============================================================

local TruckSkins
do
	local m = R51 and R51:FindFirstChild("TruckSkins")
	if m then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then TruckSkins = res end
	end
end

local ClassConfig
do
	local s = RS:FindFirstChild("Shared")
	local m = s and s:FindFirstChild("ClassConfig")
	if m then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then ClassConfig = res end
	end
end

local FALLBACK_CLASSES = {
	"None", "Scavenger", "Medic", "Vampire", "Juggernaut", "Lazarus",
	"Mechanic", "Firebug", "Hustler", "Trucker", "Speedster", "Sharpshooter",
	"Tinfoil", "Grey", "RocketScientist",
}

local function classList()
	local order = ClassConfig and ClassConfig.ORDER
	if type(order) == "table" then
		local out = {}
		for _, entry in ipairs(order) do
			if type(entry) == "string" then out[#out + 1] = entry end
		end
		if #out > 0 then return out end
	end
	return FALLBACK_CLASSES
end

local function truckIds()
	local out = {}
	if TruckSkins and TruckSkins.Sorted then
		local ok, list = pcall(TruckSkins.Sorted)
		if ok and type(list) == "table" then
			for _, entry in ipairs(list) do
				if type(entry) == "string" then
					out[#out + 1] = entry
				elseif type(entry) == "table" then
					local id = entry.id or entry.name or entry[1]
					if type(id) == "string" then out[#out + 1] = id end
				end
			end
		end
	end
	return out
end

local function ownsTruck(id)
	if TruckSkins and TruckSkins.Owns then
		local ok, res = pcall(TruckSkins.Owns, plr, id)
		if ok then return not not res end
	end
	return false
end

local function equipTruck(id)
	if not id then return false end
	return fire("TruckEquip", id)
end

local function bestOwnedTruck()
	local best
	for _, id in ipairs(truckIds()) do
		if ownsTruck(id) then best = id end
	end
	return best
end

local truckTried = {}
local classTried = {}

local function tryGarage()
	if S.equipBest then
		local id = bestOwnedTruck()
		if id and plr:GetAttribute("R51Truck") ~= id then equipTruck(id) end
		S.equipBest = false
	end
	if S.autoTruck then
		local cur = plr:GetAttribute("R51Truck")
		if not cur or cur == "" then equipTruck(bestOwnedTruck() or "Classic") end
	end
	if S.buyTrucks then
		for _, id in ipairs(truckIds()) do
			if not ownsTruck(id) and not truckTried[id] then
				truckTried[id] = true
				if equipTruck(id) then log("truck %s equipped", tostring(id)) end
			end
		end
	end
	if S.autoClass then
		local want = S.classChoice or "None"
		if plr:GetAttribute("R51Class") ~= want and not classTried[want] then
			if not fire("ClassEquip", want) then classTried[want] = true end
		end
	end
end

-- ============================================================
-- ESP
-- ============================================================

local espObjects = {}
local espNext = 0

local COLORS = {
	player = Color3.fromRGB(90, 200, 255),
	enemy = Color3.fromRGB(255, 70, 70),
	loot = Color3.fromRGB(255, 210, 70),
	shop = Color3.fromRGB(120, 255, 170),
	health = Color3.fromRGB(90, 220, 120),
}

local function espObjectFor(inst)
	local o = espObjects[inst]
	if not o then
		o = {
			box = Drawing.new("Square"),
			label = Drawing.new("Text"),
			bar = Drawing.new("Square"),
			barBg = Drawing.new("Square"),
		}
		o.box.Thickness = 1
		o.box.Filled = false
		o.box.Transparency = 0.85
		o.label.Size = 13
		o.label.Center = true
		o.label.Outline = true
		o.label.OutlineColor = Color3.new(0, 0, 0)
		o.bar.Filled = true
		o.barBg.Filled = true
		o.barBg.Color = Color3.new(0, 0, 0)
		espObjects[inst] = o
	end
	return o
end

local function hideEsp(o)
	o.box.Visible = false
	o.label.Visible = false
	o.bar.Visible = false
	o.barBg.Visible = false
end

local function draw(inst, pos, color, text, used, cam, healthPct)
	if not pos then return end
	local dist = (pos - cam.CFrame.Position).Magnitude
	if dist < 1 or dist > num(S.espMax, 500) then return end
	local screen, onScreen = cam:WorldToViewportPoint(pos)
	if not onScreen or screen.Z <= 0 then return end

	local o = espObjectFor(inst)
	used[inst] = true

	local h = math.clamp(1600 / dist, 10, 300)
	local w = h * 0.55
	local top = Vector2.new(screen.X - w / 2, screen.Y - h / 2)

	o.box.Color = color
	o.box.Position = top
	o.box.Size = Vector2.new(w, h)
	o.box.Visible = true

	if healthPct and S.espHealth then
		local barW = math.max(w * 0.15, 2)
		o.barBg.Position = Vector2.new(top.X - barW - 3, top.Y)
		o.barBg.Size = Vector2.new(barW, h)
		o.barBg.Visible = true
		o.bar.Color = COLORS.health
		o.bar.Size = Vector2.new(barW, h * math.clamp(healthPct, 0, 1))
		o.bar.Position = Vector2.new(top.X - barW - 3, top.Y + h - h * math.clamp(healthPct, 0, 1))
		o.bar.Visible = true
	else
		o.bar.Visible = false
		o.barBg.Visible = false
	end

	if S.espNames and text and text ~= "" then
		o.label.Text = string.format("%s [%d]", text, math.floor(dist))
		o.label.Color = color
		o.label.Position = Vector2.new(screen.X, top.Y - 16)
		o.label.Visible = true
	else
		o.label.Visible = false
	end
end

local function espStep()
	local cam = camera()
	if not cam then return end
	local used = {}

	if S.espPlayers then
		for _, other in ipairs(Players:GetPlayers()) do
			if other ~= plr and other.Character then
				local hum = other.Character:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					draw(other.Character, pivotOf(other.Character), COLORS.player, other.Name, used, cam, hum.Health / math.max(hum.MaxHealth, 1))
				end
			end
		end
	end

	if S.espEnemies then
		for _, model in ipairs(enemies()) do
			local hum = model:FindFirstChildOfClass("Humanoid")
			local pct = hum and hum.MaxHealth > 0 and hum.Health / hum.MaxHealth or nil
			draw(model, pivotOf(model), COLORS.enemy, model.Name, used, cam, pct)
		end
	end

	if S.espLoot then
		for _, inst in ipairs(grabTargets()) do
			draw(inst, inst.PrimaryPart.Position, COLORS.loot, kindOf(inst) or inst.Name, used, cam, nil)
		end
	end

	if S.espShops then
		for _, d in ipairs(Workspace:GetDescendants()) do
			if d:IsA("ProximityPrompt") and (d.ActionText == "Buy" or d.ActionText == "Sell") then
				draw(d.Parent, pivotOf(d.Parent), COLORS.shop, d.ActionText, used, cam, nil)
			end
		end
	end

	for inst, o in pairs(espObjects) do
		if not used[inst] then hideEsp(o) end
	end
end

-- ============================================================
-- movement and world
-- ============================================================

local flyVel, flyGyro

local function stopFly()
	if flyVel then
		pcall(function() flyVel:Destroy() end)
		flyVel = nil
	end
	if flyGyro then
		pcall(function() flyGyro:Destroy() end)
		flyGyro = nil
	end
	local hum = humanoid()
	if hum then
		pcall(function() hum.PlatformStand = false end)
	end
end

local function flyStep()
	local r, hum, cam = root(), humanoid(), camera()
	if not (r and hum and cam) then return end
	if not S.fly then
		stopFly()
		return
	end
	if not flyVel or flyVel.Parent ~= r then
		stopFly()
		flyVel = Instance.new("BodyVelocity")
		flyVel.MaxForce = Vector3.new(1e6, 1e6, 1e6)
		flyVel.P = 1250
		flyVel.Parent = r
		flyGyro = Instance.new("BodyGyro")
		flyGyro.MaxTorque = Vector3.new(1e6, 1e6, 1e6)
		flyGyro.P = 3000
		flyGyro.D = 500
		flyGyro.Parent = r
	end
	local dir = Vector3.new(0, 0, 0)
	local cf = cam.CFrame
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then dir += cf.LookVector end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then dir -= cf.LookVector end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then dir += cf.RightVector end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then dir -= cf.RightVector end
	if UserInputService:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.new(0, 1, 0) end
	if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then dir -= Vector3.new(0, 1, 0) end
	if dir.Magnitude > 0 then dir = dir.Unit * num(S.flySpeed, 60) end
	flyVel.Velocity = dir
	flyGyro.CFrame = CFrame.new(r.Position, r.Position + cf.LookVector)
	pcall(function() hum.PlatformStand = true end)
end

local function noclipStep()
	local c = character()
	if not c then return end
	for _, d in ipairs(c:GetDescendants()) do
		if d:IsA("BasePart") then d.CanCollide = not S.noclip end
	end
end

local fullbrightSaved

local function applyFullbright()
	if S.fullbright then
		if not fullbrightSaved then
			fullbrightSaved = {
				Ambient = Lighting.Ambient,
				OutdoorAmbient = Lighting.OutdoorAmbient,
				Brightness = Lighting.Brightness,
				ClockTime = Lighting.ClockTime,
				FogEnd = Lighting.FogEnd,
				GlobalShadows = Lighting.GlobalShadows,
			}
		end
		Lighting.Ambient = Color3.fromRGB(190, 190, 190)
		Lighting.OutdoorAmbient = Color3.fromRGB(190, 190, 190)
		Lighting.Brightness = 3
		Lighting.ClockTime = 14
		Lighting.FogEnd = 1e6
		Lighting.GlobalShadows = false
	elseif fullbrightSaved then
		local s = fullbrightSaved
		fullbrightSaved = nil
		pcall(function()
			Lighting.Ambient = s.Ambient
			Lighting.OutdoorAmbient = s.OutdoorAmbient
			Lighting.Brightness = s.Brightness
			Lighting.ClockTime = s.ClockTime
			Lighting.FogEnd = s.FogEnd
			Lighting.GlobalShadows = s.GlobalShadows
		end)
	end
end

local function instantInteractStep()
	local lp = charPos()
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("ProximityPrompt") then
			local p = pivotOf(d.Parent)
			if p and (p - lp).Magnitude < 140 then
				if d.HoldDuration ~= 0 then pcall(function() d.HoldDuration = 0 end) end
				if d.MaxActivationDistance < 80 then pcall(function() d.MaxActivationDistance = 80 end) end
			end
		end
	end
end

local function ammoStep()
	tryGrab(num(S.grabReach, 16))
	local p = nearPrompt(function(d)
		local n = (d.ActionText .. " " .. d:GetFullName()):lower()
		return n:find("ammo")
	end, 30)
	if p then pcall(fireproximityprompt, p) end
end

-- ============================================================
-- loops
-- ============================================================

local connections = {}
local function track(conn)
	connections[#connections + 1] = conn
	return conn
end

local function guarded(name, fn)
	return function(...)
		if not alive() then return nil end
		local ok, a = pcall(fn, ...)
		if not ok then
			warnOnce(name, "%s error: %s", name, tostring(a))
			return nil
		end
		return a
	end
end

task.spawn(function()
	while alive() do
		if S.autoDrive then guarded("drive", driveStep)() end
		task.wait(0.08)
	end
end)

task.spawn(function()
	while alive() do
		local t = truck()
		if t then
			local hp = num(t:GetAttribute("Health"), 0)
			local hpMax = num(t:GetAttribute("HealthMax"), 0)
			if S.autoRepair and hpMax > 0 and (hp / hpMax) * 100 < num(S.repairBelow, 60) then
				guarded("repair", function() return repairTruck(t) end)()
			end
			local fuel = num(t:GetAttribute("Fuel"), 0)
			local fuelMax = num(t:GetAttribute("FuelMax"), 0)
			if S.autoRefuel and fuelMax > 0 and (fuel / fuelMax) * 100 < num(S.refuelBelow, 30) then
				if not guarded("refuel", function() return pourFuel(t) end)() and S.autoBuyGas then
					guarded("buygas", function() return buyGas(t) end)()
				end
			end
			if S.autoUpgrade then guarded("upgrade", function() return tryUpgrade(t) end)() end
		end
		task.wait(1)
	end
end)

task.spawn(function()
	while alive() do
		if S.autoGrab then
			local got = guarded("grab", function() return tryGrab(num(S.grabReach, 16)) end)()
			if got and S.stowAfter then
				task.wait(0.15)
				guarded("stash", function() return fire("PackStash") end)()
			end
		end
		task.wait(0.3)
	end
end)

task.spawn(function()
	while alive() do
		if S.autoSell then guarded("sell", trySell)() end
		if S.infiniteAmmo then guarded("ammo", ammoStep)() end
		task.wait(1.5)
	end
end)

task.spawn(function()
	while alive() do
		guarded("rapid", rapidStep)()
		if S.killAura then guarded("aura", killAuraMelee)() end
		task.wait(0.05)
	end
end)

task.spawn(function()
	while alive() do
		if S.autoHeal then guarded("heal", tryHeal)() end
		if S.autoCrewRevive then guarded("crewrevive", tryCrewRevive)() end
		if S.autoRevive and plr:GetAttribute("R51Down") then
			guarded("revive", function()
				fire("ReviveSelf")
				if num(plr:GetAttribute("R51CrewReviveCredits"), 0) > 0 then
					fire("CrewReviveCredit")
				end
			end)()
		end
		if S.autoRespawn then
			local hum = humanoid()
			if hum and hum.Health <= 0 then
				guarded("respawn", function()
					if not clickRespawn() then fire("ReviveSelf") end
				end)()
			end
		end
		task.wait(0.75)
	end
end)

task.spawn(function()
	while alive() do
		guarded("garage", tryGarage)()
		if S.instantInteract then guarded("instant", instantInteractStep)() end
		task.wait(S.instantInteract and 1 or 3)
	end
end)

task.spawn(function()
	while alive() do
		guarded("bright", applyFullbright)()
		task.wait(0.5)
	end
end)

track(RunService.RenderStepped:Connect(function()
	if not alive() then return end
	if S.fly or flyVel then pcall(flyStep) end
	if S.noclip then pcall(noclipStep) end
	local hum = humanoid()
	if hum and math.abs(hum.WalkSpeed - num(S.walkSpeed, 16)) > 0.05 then
		hum.WalkSpeed = num(S.walkSpeed, 16)
	end
	if S.tracers then
		pcall(shotStep)
		pcall(tracerStep)
	end
	if S.showFov then pcall(fovStep) elseif fovCircle.Visible then fovCircle.Visible = false end
	if S.espPlayers or S.espEnemies or S.espLoot or S.espShops then
		if os.clock() >= espNext then
			espNext = os.clock() + 0.05
			pcall(espStep)
		end
	end
end))

track(UserInputService.JumpRequest:Connect(function()
	if alive() and S.infJump then
		local hum = humanoid()
		if hum and hum:GetState() ~= Enum.HumanoidStateType.Seated then
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
		end
	end
end))

-- ============================================================
-- UI
-- ============================================================

local C = {
	bg = Color3.fromRGB(18, 19, 23),
	panel = Color3.fromRGB(26, 27, 33),
	panel2 = Color3.fromRGB(33, 35, 42),
	stroke = Color3.fromRGB(48, 50, 60),
	text = Color3.fromRGB(236, 238, 244),
	dim = Color3.fromRGB(148, 153, 166),
	accent = Color3.fromRGB(72, 138, 182),
	off = Color3.fromRGB(62, 65, 76),
}

local FONT = Enum.Font.GothamMedium
local FONT_BOLD = Enum.Font.GothamBold

local function corner(inst, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 6)
	c.Parent = inst
	return c
end

local function outline(inst, color, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or C.stroke
	s.Thickness = 1
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = inst
	return s
end

local function label(parent, value, size, color, bold)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Text = value
	t.Font = bold and FONT_BOLD or FONT
	t.TextSize = size or 13
	t.TextColor3 = color or C.text
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.TextYAlignment = Enum.TextYAlignment.Center
	t.Parent = parent
	return t
end

local guiParent
do
	local ok, hui = pcall(function() return gethui and gethui() end)
	if ok and typeof(hui) == "Instance" then
		guiParent = hui
	else
		guiParent = plr:WaitForChild("PlayerGui")
	end
end

local screen = Instance.new("ScreenGui")
screen.Name = "R51Menu"
screen.ResetOnSpawn = false
screen.IgnoreGuiInset = true
screen.DisplayOrder = 999
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screen.Parent = guiParent

local window = Instance.new("Frame")
window.Size = UDim2.fromOffset(600, 470)
window.Position = UDim2.new(0.5, -300, 0.5, -235)
window.BackgroundColor3 = C.bg
window.BorderSizePixel = 0
window.Active = true
window.Parent = screen
corner(window, 10)
outline(window, C.stroke, 0.15)

local titleBar = Instance.new("Frame")
titleBar.Size = UDim2.new(1, 0, 0, 36)
titleBar.BackgroundColor3 = C.panel
titleBar.BorderSizePixel = 0
titleBar.Parent = window
corner(titleBar, 10)

local titleFix = Instance.new("Frame")
titleFix.Size = UDim2.new(1, 0, 0, 10)
titleFix.Position = UDim2.new(0, 0, 1, -10)
titleFix.BackgroundColor3 = C.panel
titleFix.BorderSizePixel = 0
titleFix.Parent = titleBar

local titleLabel = label(titleBar, "ASTRA X", 14, C.text, true)
titleLabel.Position = UDim2.fromOffset(14, 0)
titleLabel.Size = UDim2.new(0, 120, 1, 0)

local subtitleLabel = label(titleBar, "Road 51 v2", 12, C.dim)
subtitleLabel.Position = UDim2.new(1, -160, 0, 0)
subtitleLabel.Size = UDim2.fromOffset(110, 36)
subtitleLabel.TextXAlignment = Enum.TextXAlignment.Right

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.fromOffset(28, 24)
closeButton.Position = UDim2.new(1, -36, 0, 6)
closeButton.BackgroundColor3 = C.panel2
closeButton.AutoButtonColor = false
closeButton.Text = "x"
closeButton.Font = FONT_BOLD
closeButton.TextSize = 14
closeButton.TextColor3 = C.dim
closeButton.Parent = titleBar
corner(closeButton, 6)

local rail = Instance.new("Frame")
rail.Position = UDim2.fromOffset(0, 36)
rail.Size = UDim2.new(0, 138, 1, -36)
rail.BackgroundColor3 = C.panel
rail.BorderSizePixel = 0
rail.Parent = window

local railLayout = Instance.new("UIListLayout")
railLayout.Padding = UDim.new(0, 4)
railLayout.SortOrder = Enum.SortOrder.LayoutOrder
railLayout.Parent = rail

local railPad = Instance.new("UIPadding")
railPad.PaddingTop = UDim.new(0, 8)
railPad.PaddingLeft = UDim.new(0, 8)
railPad.PaddingRight = UDim.new(0, 8)
railPad.Parent = rail

local tabs = {}

local function selectTab(tab)
	for _, t in ipairs(tabs) do
		t.page.Visible = (t == tab)
		t.button.BackgroundColor3 = (t == tab) and C.panel2 or C.panel
		t.button.TextColor3 = (t == tab) and C.text or C.dim
		t.accent.Visible = (t == tab)
	end
end

local function makeTab(name)
	local index = #tabs + 1
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(1, 0, 0, 32)
	button.BackgroundColor3 = C.panel
	button.AutoButtonColor = false
	button.Text = "   " .. name
	button.Font = FONT
	button.TextSize = 13
	button.TextColor3 = C.dim
	button.TextXAlignment = Enum.TextXAlignment.Left
	button.LayoutOrder = index
	button.Parent = rail
	corner(button, 7)

	local accent = Instance.new("Frame")
	accent.Size = UDim2.new(0, 3, 0, 16)
	accent.Position = UDim2.fromOffset(0, 8)
	accent.BackgroundColor3 = C.accent
	accent.BorderSizePixel = 0
	accent.Visible = false
	accent.Parent = button
	corner(accent, 2)

	local page = Instance.new("ScrollingFrame")
	page.Position = UDim2.fromOffset(146, 44)
	page.Size = UDim2.new(1, -160, 1, -54)
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.ScrollBarThickness = 3
	page.ScrollBarImageColor3 = Color3.fromRGB(78, 82, 96)
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.CanvasSize = UDim2.new()
	page.Visible = false
	page.Parent = window

	local pagePad = Instance.new("UIPadding")
	pagePad.PaddingRight = UDim.new(0, 6)
	pagePad.PaddingBottom = UDim.new(0, 10)
	pagePad.Parent = page

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = page

	local tab = { name = name, button = button, accent = accent, page = page, order = 0 }
	tabs[#tabs + 1] = tab
	button.MouseButton1Click:Connect(function()
		if alive() then selectTab(tab) end
	end)
	return tab
end

local activeSlider = nil

track(UserInputService.InputChanged:Connect(function(input)
	if activeSlider and input.UserInputType == Enum.UserInputType.MouseMovement then
		if not alive() then return end
		pcall(activeSlider, input.Position.X)
	end
end))

track(UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then activeSlider = nil end
end))

local function makeSection(tab, name)
	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.new(1, 0, 0, 0)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.LayoutOrder = tab.order + 1
	tab.order = tab.order + 1
	holder.Parent = tab.page

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = holder

	local head = label(holder, name:upper(), 11, C.dim, true)
	head.Size = UDim2.new(1, 0, 0, 18)
	head.LayoutOrder = 0

	local section = { order = 0 }

	local function row(height)
		section.order = section.order + 1
		local r = Instance.new("Frame")
		r.Size = UDim2.new(1, 0, 0, height)
		r.BackgroundColor3 = C.panel
		r.BorderSizePixel = 0
		r.LayoutOrder = section.order
		r.Parent = holder
		corner(r, 7)
		return r
	end

	function section:Toggle(text, desc, default, callback)
		local r = row(desc and 44 or 34)
		local title = label(r, text, 13, C.text)
		title.Position = UDim2.fromOffset(10, desc and 6 or 0)
		title.Size = UDim2.new(1, -70, 0, desc and 18 or 34)
		if desc then
			local sub = label(r, desc, 11, C.dim)
			sub.Position = UDim2.fromOffset(10, 24)
			sub.Size = UDim2.new(1, -70, 0, 14)
		end

		local switch = Instance.new("Frame")
		switch.Size = UDim2.fromOffset(34, 18)
		switch.Position = UDim2.new(1, -44, 0.5, -9)
		switch.BackgroundColor3 = default and C.accent or C.off
		switch.BorderSizePixel = 0
		switch.Parent = r
		corner(switch, 9)

		local knob = Instance.new("Frame")
		knob.Size = UDim2.fromOffset(14, 14)
		knob.Position = default and UDim2.fromOffset(18, 2) or UDim2.fromOffset(2, 2)
		knob.BackgroundColor3 = Color3.fromRGB(240, 242, 248)
		knob.BorderSizePixel = 0
		knob.Parent = switch
		corner(knob, 7)

		local state = default and true or false
		local function set(v)
			state = v and true or false
			switch.BackgroundColor3 = state and C.accent or C.off
			knob.Position = state and UDim2.fromOffset(18, 2) or UDim2.fromOffset(2, 2)
			pcall(callback, state)
		end

		local click = Instance.new("TextButton")
		click.Size = UDim2.new(1, 0, 1, 0)
		click.BackgroundTransparency = 1
		click.Text = ""
		click.AutoButtonColor = false
		click.Parent = r
		click.MouseButton1Click:Connect(function()
			if alive() then set(not state) end
		end)

		return { Set = function(_, v) set(v) end }
	end

	function section:Button(text, desc, callback)
		local r = row(desc and 44 or 32)
		r.BackgroundColor3 = C.panel2
		local title = label(r, text, 13, C.text)
		title.Position = UDim2.fromOffset(10, desc and 6 or 0)
		title.Size = UDim2.new(1, -20, 0, desc and 18 or 32)
		if desc then
			local sub = label(r, desc, 11, C.dim)
			sub.Position = UDim2.fromOffset(10, 24)
			sub.Size = UDim2.new(1, -20, 0, 14)
		end
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(1, 0, 1, 0)
		b.BackgroundTransparency = 1
		b.Text = ""
		b.Parent = r
		b.MouseButton1Click:Connect(function()
			if alive() then pcall(callback) end
		end)
		return r
	end

	function section:Slider(text, min, max, default, rounding, suffix, callback)
		local r = row(48)
		local title = label(r, text, 13, C.text)
		title.Position = UDim2.fromOffset(10, 5)
		title.Size = UDim2.new(1, -100, 0, 18)

		local valueLabel = label(r, tostring(default) .. (suffix or ""), 12, C.dim, true)
		valueLabel.Position = UDim2.new(1, -96, 0, 5)
		valueLabel.Size = UDim2.fromOffset(86, 18)
		valueLabel.TextXAlignment = Enum.TextXAlignment.Right

		local bar = Instance.new("Frame")
		bar.Position = UDim2.fromOffset(10, 32)
		bar.Size = UDim2.new(1, -20, 0, 5)
		bar.BackgroundColor3 = C.off
		bar.BorderSizePixel = 0
		bar.Parent = r
		corner(bar, 3)

		local fill = Instance.new("Frame")
		fill.Size = UDim2.new(0, 0, 1, 0)
		fill.BackgroundColor3 = C.accent
		fill.BorderSizePixel = 0
		fill.Parent = bar
		corner(fill, 3)

		local drag = Instance.new("TextButton")
		drag.Size = UDim2.new(1, 0, 0, 24)
		drag.Position = UDim2.fromOffset(0, -10)
		drag.BackgroundTransparency = 1
		drag.Text = ""
		drag.AutoButtonColor = false
		drag.Parent = bar

		local value = default

		local function snap(v)
			if rounding and rounding > 0 then
				local mult = 10 ^ rounding
				return math.floor(v * mult + 0.5) / mult
			end
			return math.floor(v + 0.5)
		end

		local function render()
			local alpha = (max > min) and math.clamp((value - min) / (max - min), 0, 1) or 0
			fill.Size = UDim2.new(alpha, 0, 1, 0)
			valueLabel.Text = tostring(snap(value)) .. (suffix or "")
		end

		local function setFromX(x)
			local pos = bar.AbsolutePosition.X
			local size = math.max(bar.AbsoluteSize.X, 1)
			local alpha = math.clamp((x - pos) / size, 0, 1)
			value = snap(min + (max - min) * alpha)
			render()
			pcall(callback, value)
		end

		drag.MouseButton1Down:Connect(function(x)
			activeSlider = setFromX
			setFromX(x)
		end)
		render()

		return {
			Get = function() return value end,
			Set = function(_, v)
				value = math.clamp(v, min, max)
				render()
				pcall(callback, value)
			end,
		}
	end

	function section:Dropdown(text, values, default, callback)
		local r = row(34)
		local title = label(r, text, 13, C.text)
		title.Position = UDim2.fromOffset(10, 0)
		title.Size = UDim2.new(0.55, 0, 1, 0)

		local current = label(r, tostring(default), 12, C.dim, true)
		current.Position = UDim2.new(0.55, 0, 0, 0)
		current.Size = UDim2.new(0.45, -24, 1, 0)
		current.TextXAlignment = Enum.TextXAlignment.Right

		local arrow = label(r, "v", 12, C.dim, true)
		arrow.Position = UDim2.new(1, -18, 0, 0)
		arrow.Size = UDim2.fromOffset(12, 34)

		section.order = section.order + 1
		local list = Instance.new("Frame")
		list.BackgroundColor3 = C.panel2
		list.BorderSizePixel = 0
		list.Size = UDim2.new(1, 0, 0, 0)
		list.Visible = false
		list.LayoutOrder = section.order
		list.Parent = holder
		corner(list, 7)

		local listLayout = Instance.new("UIListLayout")
		listLayout.Padding = UDim.new(0, 2)
		listLayout.Parent = list

		local listPad = Instance.new("UIPadding")
		listPad.PaddingTop = UDim.new(0, 4)
		listPad.PaddingBottom = UDim.new(0, 4)
		listPad.PaddingLeft = UDim.new(0, 6)
		listPad.PaddingRight = UDim.new(0, 6)
		listPad.Parent = list

		local selected = default
		local shown = false

		local function setShown(v)
			shown = v
			list.Visible = v
			list.Size = UDim2.new(1, 0, 0, v and math.min(#values * 26 + 8, 210) or 0)
		end

		for _, option in ipairs(values) do
			local b = Instance.new("TextButton")
			b.Size = UDim2.new(1, 0, 0, 24)
			b.BackgroundColor3 = C.panel
			b.AutoButtonColor = false
			b.Text = tostring(option)
			b.Font = FONT
			b.TextSize = 12
			b.TextColor3 = (option == selected) and C.text or C.dim
			b.TextXAlignment = Enum.TextXAlignment.Left
			b.Parent = list
			corner(b, 5)
			b.MouseButton1Click:Connect(function()
				if not alive() then return end
				selected = option
				current.Text = tostring(option)
				setShown(false)
				pcall(callback, option)
			end)
		end

		local open = Instance.new("TextButton")
		open.Size = UDim2.new(1, 0, 1, 0)
		open.BackgroundTransparency = 1
		open.Text = ""
		open.AutoButtonColor = false
		open.Parent = r
		open.MouseButton1Click:Connect(function()
			if alive() then setShown(not shown) end
		end)

		return { Get = function() return selected end }
	end

	return section
end

local function makeMenuTab(name)
	local tab = makeTab(name)
	function tab:Section(sectionName)
		return makeSection(self, sectionName)
	end
	return tab
end

local UI = {
	truck = makeMenuTab("Truck"),
	loot = makeMenuTab("Loot"),
	combat = makeMenuTab("Combat"),
	garage = makeMenuTab("Garage"),
	visuals = makeMenuTab("Visuals"),
	world = makeMenuTab("Player & World"),
}

-- Truck ------------------------------------------------------

local drivingSection = UI.truck:Section("Driving")

drivingSection:Toggle("Auto Drive", "Boards the truck and follows the road", false, function(v) S.autoDrive = v end)
drivingSection:Toggle("Use Boost", "Holds boost while driving", false, function(v) S.boost = v end)
drivingSection:Slider("Boost Min Fuel", 0, 100, 25, 0, "%", function(v) S.boostMinFuel = v end)
drivingSection:Toggle("Infinite Ammo", "Picks up ammo and fires ammo prompts", false, function(v) S.infiniteAmmo = v end)

local maintenance = UI.truck:Section("Maintenance")

maintenance:Toggle("Auto Repair", "Repairs the truck with a kit when health drops", false, function(v) S.autoRepair = v end)
maintenance:Slider("Repair Below", 0, 100, 60, 0, "%", function(v) S.repairBelow = v end)
maintenance:Toggle("Auto Refuel", "Pours a gas can into the tank", false, function(v) S.autoRefuel = v end)
maintenance:Slider("Refuel Below", 0, 100, 30, 0, "%", function(v) S.refuelBelow = v end)
maintenance:Toggle("Auto Buy Gas", "Fires a gas or fuel prompt", false, function(v) S.autoBuyGas = v end)
maintenance:Toggle("Auto Upgrade", "Buys the priciest affordable workbench upgrade", false, function(v) S.autoUpgrade = v end)

-- Loot -------------------------------------------------------

local pickup = UI.loot:Section("Pickup")

pickup:Toggle("Auto Grab", "Grabs the nearest item in reach; it comes to your hands", false, function(v) S.autoGrab = v end)
pickup:Toggle("Stow After Pickup", "Stashes into the pack after each grab", false, function(v) S.stowAfter = v end)
pickup:Slider("Grab Reach", 4, 60, 16, 0, " studs", function(v) S.grabReach = v end)

local selling = UI.loot:Section("Selling")

selling:Toggle("Auto Sell", "Sells the pack once a sell counter is open", false, function(v) S.autoSell = v end)
selling:Toggle("Wait For A Full Load", "Only sells when the pack is full", false, function(v) S.waitFull = v end)

-- Combat -----------------------------------------------------

local aim = UI.combat:Section("Silent Aim")

aim:Toggle("Silent Aim", "Every shot goes to the target; the camera does not move", false, function(v) S.silentAim = v end)
aim:Slider("Silent Aim Range", 50, 1000, 250, 0, " studs", function(v) S.silentRange = v end)
aim:Toggle("Visibility Check", "Ignore targets behind walls", true, function(v) S.silentVisible = v end)
aim:Toggle("Boss Weak Spots", "Aim at WeakParts when the boss has them", false, function(v) S.bossWeak = v end)
aim:Toggle("Show Fov", nil, false, function(v)
	S.showFov = v
	if not v then fovCircle.Visible = false end
end)
aim:Slider("Fov Radius", 10, 360, 120, 0, " deg", function(v) S.fov = v end)

local rapid = UI.combat:Section("Rapid Fire & Tracers")

rapid:Toggle("Rapid Fire", "Divides the gun's own fire interval; never empties the cylinder", false, function(v) S.rapidFire = v end)
rapid:Slider("Rapid Multiplier", 1, 10, 2, 0, "x", function(v) S.rapidMult = v end)
rapid:Toggle("Bullet Tracers", "Draws a line from the muzzle to the impact", true, function(v) S.tracers = v end)
rapid:Slider("Tracer R", 0, 255, 120, 0, "", function(v) S.tracerR = v end)
rapid:Slider("Tracer G", 0, 255, 220, 0, "", function(v) S.tracerG = v end)
rapid:Slider("Tracer B", 0, 255, 255, 0, "", function(v) S.tracerB = v end)
rapid:Slider("Tracer Life", 0.05, 2, 0.35, 2, " s", function(v) S.tracerLife = v end)
rapid:Slider("Tracer Width", 1, 10, 2, 0, " px", function(v) S.tracerThick = v end)

local aura = UI.combat:Section("Kill Aura & Survival")

aura:Toggle("Kill Aura", "Swings the held tool and locks shots on nearby enemies", false, function(v) S.killAura = v end)
aura:Slider("Kill Aura Range", 4, 80, 18, 0, " studs", function(v) S.auraRange = v end)
aura:Toggle("Auto Heal", nil, false, function(v) S.autoHeal = v end)
aura:Slider("Heal Below", 0, 100, 50, 0, "%", function(v) S.healBelow = v end)
aura:Toggle("Auto Revive", nil, false, function(v) S.autoRevive = v end)
aura:Toggle("Auto Respawn", nil, false, function(v) S.autoRespawn = v end)
aura:Toggle("Auto Crew Revive", nil, false, function(v) S.autoCrewRevive = v end)

-- Garage -----------------------------------------------------

local trucks = UI.garage:Section("Trucks")

trucks:Toggle("Auto Truck", "Keeps a truck equipped", false, function(v) S.autoTruck = v end)
trucks:Toggle("Buy New Trucks", "Tries TruckEquip on every truck you do not own", false, function(v)
	S.buyTrucks = v
	truckTried = {}
end)
trucks:Button("Equip Best Owned", "Equips the best truck the account owns", function()
	local id = bestOwnedTruck()
	if id then
		equipTruck(id)
		log("equipped %s", tostring(id))
	else
		log("no owned truck found")
	end
end)

local classGroup = UI.garage:Section("Class")

classGroup:Toggle("Auto Class", nil, false, function(v)
	S.autoClass = v
	if v then classTried = {} end
end)

local classes = classList()
classGroup:Dropdown("Class", classes, classes[1] or "None", function(v)
	S.classChoice = v or "None"
	classTried = {}
end)

-- Visuals ----------------------------------------------------

local espGroup = UI.visuals:Section("ESP")

espGroup:Toggle("Players", nil, false, function(v) S.espPlayers = v end)
espGroup:Toggle("Enemies", nil, false, function(v) S.espEnemies = v end)
espGroup:Toggle("Loot", nil, false, function(v) S.espLoot = v end)
espGroup:Toggle("Shops", nil, false, function(v) S.espShops = v end)
espGroup:Toggle("Show Names + Distance", nil, true, function(v) S.espNames = v end)
espGroup:Toggle("Health Bars", nil, true, function(v) S.espHealth = v end)
espGroup:Slider("Max Distance", 50, 2000, 500, 0, "", function(v) S.espMax = v end)

local debugGroup = UI.visuals:Section("Debug")

local function printState()
	local t = truck()
	local hum = humanoid()
	local c = equippedGun()
	log("driving=%s truck=%s fuel=%s hp=%s speed=%s mile=%s",
		tostring(isDriving(t)), t and t.Name or "none",
		tostring(t and t:GetAttribute("Fuel")), tostring(t and t:GetAttribute("Health")),
		tostring(t and t:GetAttribute("Speed")), tostring(t and t:GetAttribute("Mile")))
	log("pack=%s/%s scrap=%s class=%s truck=%s gun=%s clip=%s",
		tostring(packCount()), tostring(plr:GetAttribute("PackMax")),
		tostring(plr:GetAttribute("R51Scrap")), tostring(plr:GetAttribute("R51Class")),
		tostring(plr:GetAttribute("R51Truck")),
		tostring(c and c.Data and c.Data.Name), tostring(c and c.Ammo and c.Ammo.Clip))
	log("enemies=%s counter=%s aimcast=%s", tostring(#enemies()), tostring(counterId), tostring(RVBullets and RVBullets.aimCast ~= nil))
end

debugGroup:Button("Print State", "Dumps truck, pack, gun and aim state", printState)

-- Player & World ---------------------------------------------

local movement = UI.world:Section("Movement")

movement:Toggle("Fly", "WASD to move, Space and Ctrl for up and down", false, function(v)
	S.fly = v
	if not v then stopFly() end
end)
movement:Slider("Fly Speed", 10, 300, 60, 0, "", function(v) S.flySpeed = v end)
movement:Toggle("Noclip", nil, false, function(v)
	S.noclip = v
	if not v then
		local c = character()
		if c then
			for _, d in ipairs(c:GetDescendants()) do
				if d:IsA("BasePart") then d.CanCollide = true end
			end
		end
	end
end)
movement:Slider("WalkSpeed", 8, 200, 16, 0, "", function(v) S.walkSpeed = v end)
movement:Toggle("Infinite Jump", nil, false, function(v) S.infJump = v end)

local worldGroup = UI.world:Section("World")

worldGroup:Toggle("Instant Interact", "Zeroes prompt hold time", false, function(v) S.instantInteract = v end)
worldGroup:Toggle("Fullbright", nil, false, function(v) S.fullbright = v end)
worldGroup:Button("Teleport To Truck", nil, function()
	if enterTruck() then log("on the seat") else log("no truck found") end
end)

-- drag / toggle ----------------------------------------------

do
	local dragging = false
	local dragStart, startPos
	titleBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = input.Position
			startPos = window.Position
		end
	end)
	track(UserInputService.InputChanged:Connect(function(input)
		if not alive() then return end
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - dragStart
			window.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))
	track(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
	end))
end

closeButton.MouseButton1Click:Connect(function()
	if alive() then screen.Enabled = false end
end)

task.spawn(function()
	while alive() do
		if UserInputService:IsKeyDown(Enum.KeyCode.RightControl) then
			if not getgenv().R51CtrlHeld then
				getgenv().R51CtrlHeld = true
				screen.Enabled = not screen.Enabled
			end
		else
			getgenv().R51CtrlHeld = false
		end
		task.wait(0.1)
	end
end)

selectTab(tabs[1])

getgenv().R51 = {
	S = S,
	set = function(key, value) S[key] = value end,
	state = printState,
	drive = function() return enterTruck() end,
	grab = function() return tryGrab(num(S.grabReach, 16)) end,
	target = function() return bestTarget(num(S.silentRange, 250), false, false) end,
	gun = equippedGun,
	tracer = function()
		local cam = camera()
		if cam then addTracer(muzzlePosition(), cam.CFrame.Position + cam.CFrame.LookVector * 100) end
	end,
}

-- ============================================================
-- cleanup
-- ============================================================

getgenv().R51MenuCleanup = function()
	if alive() then return end
	for _, conn in ipairs(connections) do
		pcall(function() conn:Disconnect() end)
	end
	connections = {}
	stopFly()
	if RVBullets and originalAimCast then RVBullets.aimCast = originalAimCast end
	pcall(function() fovCircle:Remove() end)
	for _, t in ipairs(tracerPool) do pcall(function() t:Remove() end) end
	tracerPool = {}
	tracers = {}
	for _, o in pairs(espObjects) do
		pcall(function() o.box:Remove() end)
		pcall(function() o.label:Remove() end)
		pcall(function() o.bar:Remove() end)
		pcall(function() o.barBg:Remove() end)
	end
	espObjects = {}
	if fullbrightSaved then
		local s = fullbrightSaved
		fullbrightSaved = nil
		pcall(function()
			Lighting.Ambient = s.Ambient
			Lighting.OutdoorAmbient = s.OutdoorAmbient
			Lighting.Brightness = s.Brightness
			Lighting.ClockTime = s.ClockTime
			Lighting.FogEnd = s.FogEnd
			Lighting.GlobalShadows = s.GlobalShadows
		end)
	end
	pcall(function() screen:Destroy() end)
end

log("loaded v2 (gen %d)", myGen)
