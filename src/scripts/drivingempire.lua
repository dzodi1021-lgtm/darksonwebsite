local Plrs = game:GetService('Players')
local RunService = game:GetService('RunService')
local CS = game:GetService('CollectionService')
local RS = game:GetService('ReplicatedStorage')

local plr = Plrs.LocalPlayer

local CONFIG = {
	jobName = 'Delivery',
	jobHub = 'deliveryHub',
	jobTier = 'HighRisk',
	-- The farm always spawns this exact truck and never any other vehicle.
	truckId = 'Ford-LTL9000-1989',
	aircraftId = 'Swift-Crestline-2026',
	fallbackAircraftId = 'Aervin-Meadow-2026',
	stallRecover = 120,
	noJobRecover = 60,
	stateRecover = 15,
	jobRetry = 1,
	rescanDelay = 5,
	spawnRetry = 10,
	trailerRetry = 4,
	airSpawnRetry = 4,
	airStartRetry = 3,
	airCutoffMargin = 8,
	santaPadPos = Vector3.new(-2980, 25, 14525),
	presentEvent = 'Winterfest2026RoadPresents',
	presentHold = 0.5,
}

if getgenv().DEFarmHud then
	pcall(function() getgenv().DEFarmHud:Destroy() end)
	getgenv().DEFarmHud = nil
end

local MY_GEN = (getgenv().DEFarmGen or 0) + 1
getgenv().DEFarmGen = MY_GEN
getgenv().DEFarmRunning = true

local function alive()
	return getgenv().DEFarmGen == MY_GEN
end

local dbg

local function log(fmt, ...)
	-- file only, keep the console clean
	if dbg then
		dbg(fmt, ...)
	end
end

local DEBUG = true
local LOG_FILE = 'defarm-debug.log'
local LOG_LIMIT = 20000
local logLines = 0
local fileOk = false

do
	if writefile then
		local ok = pcall(function()
			writefile(LOG_FILE, ('=== defarm debug started %s ===\n'):format(os.date('%Y-%m-%d %H:%M:%S')))
		end)
		fileOk = ok
	end
end

local function debugOn()
	return getgenv().DEFarmDebug ~= false
end

dbg = function(fmt, ...)
	if not DEBUG or not debugOn() or not alive() then return end
	local msg = string.format(fmt, ...)
	-- file only, keep the console clean
	if fileOk and logLines < LOG_LIMIT then
		logLines += 1
		pcall(appendfile, LOG_FILE, ('%s %s\n'):format(os.date('%H:%M:%S'), msg))
		if logLines == LOG_LIMIT then
			pcall(appendfile, LOG_FILE, '=== log limit reached, file stops here ===\n')
		end
	end
end

local function requireRS(path)
	local node = RS
	for part in path:gmatch('[^%.]+') do
		node = node and node:FindFirstChild(part)
		if not node then error('missing module: ' .. path, 0) end
	end
	return require(node)
end

local sessionStart = tick()
local cashBase
local moneyLabel

local function findMoneyLabel()
	local gui = plr:FindFirstChild('PlayerGui')
	local hud = gui and gui:FindFirstChild('HUD')
	hud = hud and hud:FindFirstChild('HUD')
	local main = hud and hud:FindFirstChild('MainHUD')
	local side = main and main:FindFirstChild('SideHUD')
	local row = side and side:FindFirstChild('BL-Row3')
	local money = row and row:FindFirstChild('Money_KEYSOLE')
	local holder = money and money:FindFirstChild('Holder')
	return holder and holder:FindFirstChild('Money') or nil
end

local function parseMoney(text)
	if type(text) ~= 'string' or text == '' then return nil end
	text = text:gsub('[%s,$]', '')
	local suffix = text:sub(-1)
	local mult = 1
	if suffix == 'K' then
		mult, text = 1e3, text:sub(1, -2)
	elseif suffix == 'M' then
		mult, text = 1e6, text:sub(1, -2)
	elseif suffix == 'B' then
		mult, text = 1e9, text:sub(1, -2)
	end
	local n = tonumber(text)
	if not n then return nil end
	return n * mult
end

local function readCash()
	if not moneyLabel or not moneyLabel.Parent then
		moneyLabel = findMoneyLabel()
	end
	if moneyLabel then
		local v = parseMoney(moneyLabel.Text)
		if v then return v end
	end
	local ls = plr:FindFirstChild('leaderstats')
	local c = ls and ls:FindFirstChild('Cash')
	if c and type(c.Value) == 'number' then
		return c.Value
	end
	return nil
end

local function fmt(n)
	local s = tostring(math.floor(math.abs(n) + 0.5))
	local k
	repeat s, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2') until k == 0
	if n < 0 then s = '-' .. s end
	return s
end

local function fmtTime(sec)
	sec = math.max(0, math.floor(sec))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	if h > 0 then
		return ('%d:%02d:%02d'):format(h, m, s)
	end
	return ('%02d:%02d'):format(m, s)
end

getgenv().DEFarmStop = function()
	getgenv().DEFarmGen = (getgenv().DEFarmGen or 0) + 1
	getgenv().DEFarmRunning = false
	if getgenv().DEFarmIdleConn then
		pcall(function() getgenv().DEFarmIdleConn:Disconnect() end)
		getgenv().DEFarmIdleConn = nil
	end
	if getgenv().DEFarmHud then
		pcall(function() getgenv().DEFarmHud:Destroy() end)
		getgenv().DEFarmHud = nil
	end
end

local farmEnabled = false

getgenv().DEFarmSetEnabled = function(value)
	farmEnabled = not not value
end

local christmasEnabled = false
local xmasStatus = 'idle'
local xmasCutoffMargin = CONFIG.airCutoffMargin
local xmasDelivered = 0

getgenv().DEChristmasSetEnabled = function(value)
	christmasEnabled = not not value
end

getgenv().DEChristmasStop = function()
	christmasEnabled = false
end

local presentsEnabled = false
local presentStatus = 'idle'
local presentCollected = 0

getgenv().DEPresentsSetEnabled = function(value)
	presentsEnabled = not not value
end

getgenv().DEPresentsStop = function()
	presentsEnabled = false
end

local function startHud()
	local ok, Fluent = pcall(function()
		return loadstring(game:HttpGet('https://github.com/dawid-scripts/Fluent/releases/latest/download/main.lua'))()
	end)
	if not ok or not Fluent then
		warn('[farm] UI failed to load: ' .. tostring(Fluent))
		return nil
	end

	getgenv().DEFarmHud = Fluent

	local Window = Fluent:CreateWindow({
		Title = 'Delivery Empire',
		SubTitle = 'made by @1vm5',
		TabWidth = 100,
		Size = UDim2.fromOffset(340, 240),
		Acrylic = true,
		Theme = 'Darker',
		MinimizeKey = Enum.KeyCode.RightControl,
	})

	local Tab = Window:AddTab({ Title = 'Farm', Icon = 'truck' })

	Tab:AddToggle(1, {
		Title = 'Delivery autofarm',
		Default = false,
		Callback = function(value)
			if type(value) == 'boolean' then
				getgenv().DEFarmSetEnabled(value)
			end
		end,
	})

	local moneyRow = Tab:AddParagraph({ Title = '+ 0 $', Content = 'money earned' })
	local timeRow = Tab:AddParagraph({ Title = '00:00', Content = 'session time' })
	local lastMoney, lastTime, lastWrite = '', '', 0

	local XmasTab = Window:AddTab({ Title = 'Christmas', Icon = 'gift' })

	XmasTab:AddToggle(1, {
		Title = "Santa's Helper autofarm",
		Default = false,
		Callback = function(value)
			if type(value) == 'boolean' then
				getgenv().DEChristmasSetEnabled(value)
			end
		end,
	})

	local xmasStatusRow = XmasTab:AddParagraph({ Title = 'idle', Content = 'Santa helper status' })
	local xmasMoneyRow = XmasTab:AddParagraph({ Title = '+ 0 $', Content = 'air money earned' })
	local xmasTimeRow = XmasTab:AddParagraph({ Title = '00:00', Content = 'air session time' })
	local xmasCashBase, xmasSessionStart, xmasWasEnabled
	local xmasLastStatus, xmasLastMoney, xmasLastTime = '', '', ''

	local PresentsTab = Window:AddTab({ Title = 'Presents', Icon = 'gift' })

	PresentsTab:AddToggle(1, {
		Title = 'Present hunt autofarm',
		Default = false,
		Callback = function(value)
			if type(value) == 'boolean' then
				getgenv().DEPresentsSetEnabled(value)
			end
		end,
	})

	local presentStatusRow = PresentsTab:AddParagraph({ Title = 'Present hunt autofarm', Content = 'idle' })
	local presentCountRow = PresentsTab:AddParagraph({ Title = '0 presents', Content = 'collected this session' })
	local presentsLastStatus, presentsLastCount = '', -1

	local DiscordTab = Window:AddTab({ Title = 'Discord', Icon = 'message-circle' })

	DiscordTab:AddParagraph({
		Title = 'Join the Discord',
		Content = 'https://discord.gg/ZmTvbWstZc',
	})

	DiscordTab:AddButton({
		Title = 'Join Discord',
		Description = 'copy the invite link to your clipboard',
		Callback = function()
			local link = 'https://discord.gg/ZmTvbWstZc'
			local ok = pcall(function() setclipboard(link) end)
			Fluent:Notify({
				Title = 'Discord',
				Content = ok and 'Invite link copied to clipboard' or link,
				Duration = 4,
			})
		end,
	})

	pcall(function() Window:SelectTab(1) end)

	return function()
		if not moneyRow.Frame.Parent then return end
		if os.clock() - lastWrite < 0.25 then return end
		lastWrite = os.clock()

		local cash = readCash()
		if cash and not cashBase then
			cashBase = cash
		end

		local elapsed = tick() - sessionStart
		local earned = (cash and cashBase) and (cash - cashBase) or 0

		local moneyText, descText
		if not cash then
			moneyText, descText = '+ 0 $', 'waiting for balance'
		else
			moneyText = ('%s %s $'):format(earned < 0 and '-' or '+', fmt(math.abs(earned)))
			descText = elapsed > 30
				and ('money earned | %s/min'):format(fmt(earned / (elapsed / 60)))
				or 'money earned'
		end

		local timeText = fmtTime(elapsed)

		if moneyText ~= lastMoney then
			lastMoney = moneyText
			moneyRow.TitleLabel.Text = moneyText
			moneyRow.DescLabel.Text = descText
		end

		if timeText ~= lastTime then
			lastTime = timeText
			timeRow.TitleLabel.Text = timeText
		end

		pcall(function()
			if xmasStatusRow.Frame.Parent then
				if christmasEnabled and not xmasWasEnabled then
					xmasWasEnabled = true
					xmasCashBase = readCash()
					xmasSessionStart = tick()
				elseif not christmasEnabled then
					xmasWasEnabled = false
				end

				if xmasStatus ~= xmasLastStatus then
					xmasLastStatus = xmasStatus
					xmasStatusRow.TitleLabel.Text = tostring(xmasStatus)
					xmasStatusRow.DescLabel.Text = ('air delivered %d | cutoff margin %ds'):format(xmasDelivered, xmasCutoffMargin)
				end

				if xmasWasEnabled then
					local xcash = readCash()
					local xearned = (xcash and xmasCashBase) and (xcash - xmasCashBase) or 0
					local xelapsed = tick() - (xmasSessionStart or tick())
					local xmoney = ('%s %s $'):format(xearned < 0 and '-' or '+', fmt(math.abs(xearned)))
					local xtime = fmtTime(xelapsed)
					if xmoney ~= xmasLastMoney then
						xmasLastMoney = xmoney
						xmasMoneyRow.TitleLabel.Text = xmoney
						local xdesc = xelapsed > 30
							and ('air money earned | %s/min'):format(fmt(xearned / (xelapsed / 60)))
							or 'air money earned'
						xmasMoneyRow.DescLabel.Text = xdesc
					end
					if xtime ~= xmasLastTime then
						xmasLastTime = xtime
						xmasTimeRow.TitleLabel.Text = xtime
					end
				end
			end
		end)

		pcall(function()
			if not presentStatusRow.Frame.Parent then return end
			if presentStatus ~= presentsLastStatus then
				presentsLastStatus = presentStatus
				presentStatusRow.TitleLabel.Text = 'Present hunt autofarm'
				presentStatusRow.DescLabel.Text = tostring(presentStatus)
			end
			if presentCollected ~= presentsLastCount then
				presentsLastCount = presentCollected
				local title = ('%d presents'):format(presentCollected)
				presentCountRow.TitleLabel.Text = title
				presentCountRow.DescLabel.Text = presentsEnabled and 'collected this session' or 'session stopped'
			end
		end)
	end
end

local updateHud

local function main()
	local delivery, deliveryUtil, vehicles, vehicleUtil, towablesUtil, towables
	local towablesData, vehicleData, tpGuard, airRunwayUtil, aircraftGroundUtil, collectibleSpawner, vehicleConstants

	do
		local ok, err = pcall(function()
			delivery = requireRS('Modules.Client.Jobs.Tasks.DeliveryJobTask')
			deliveryUtil = requireRS('Modules.Shared.Jobs.Delivery.DeliveryUtil')
			vehicles = requireRS('Modules.Client.Vehicles.VehicleController')
			vehicleUtil = requireRS('Modules.Shared.Vehicles.VehicleUtil')
			towablesUtil = requireRS('Modules.Shared.Towables.TowablesUtil')
			towables = requireRS('Modules.Client.Towables.TowablesController')
			towablesData = requireRS('Modules.Shared.DataManager.Data.TowablesData')
			vehicleData = requireRS('Modules.Shared.DataManager.Data.VehicleData')
			tpGuard = requireRS('Modules.Client.Exploit.VehicleTeleportDetectionController')
			airRunwayUtil = requireRS('Modules.Shared.Jobs.Delivery.AirRunwayUtil')
			aircraftGroundUtil = requireRS('Modules.Shared.Vehicles.AircraftGroundUtil')
			collectibleSpawner = requireRS('Modules.Client.CollectibleSpawner.CollectibleSpawnerController')
			vehicleConstants = requireRS('Modules.Shared.Vehicles.VehicleConstants')
		end)
		if not ok then
			warn('[farm] modules: ' .. tostring(err))
			return
		end
	end

	pcall(function()
		local idle = requireRS('Modules.Client.AFK.PlayerIdleDetectionController')
		if idle then
			for _, sig in ipairs({ idle.PlayerIdle, idle.PlayerAFK }) do
				if type(sig) == 'table' then
					sig.Fire = function() end
					sig.FireCache = function() end
				end
			end
		end
	end)

	pcall(function()
		if getconnections then
			for _, c in ipairs(getconnections(plr.Idled)) do
				pcall(function() c:Disable() end)
			end
		end
	end)

	local function pokeClient()
		local vu = game:GetService('VirtualUser')
		pcall(function()
			vu:CaptureController()
			vu:ClickButton2(Vector2.new(2, 2))
		end)
	end

	pcall(function()
		if getgenv().DEFarmIdleConn then
			getgenv().DEFarmIdleConn:Disconnect()
		end
	end)

	local idleConn = plr.Idled:Connect(function()
		pokeClient()
	end)
	getgenv().DEFarmIdleConn = idleConn

	local hover, hoverPart
	local function clearHover()
		if hover then hover:Destroy() end
		hover, hoverPart = nil, nil
	end

	local carId, trailerId, spawnAt, trailerAt, lastScan
	local curTarget, curLoc, curPhase, lastTick, lastFire, progressAt, lastTp, lastChar, lastState, retryAt
	local jobAt, jobStartAt
	local tpYaw, stuckKey, stuckSince, stuckSig = 0, nil, nil, nil
	local lastGoodAt = tick()
	local recoveries = 0
	local jobReqN, jobReqLog, lastJobId, noStateSince, jobEndFired = 0, nil, nil, nil, false
	local sells, fails, lastStatusAt = 0, 0, tick()
	local dropTarget, dropStart, dropItems, dropDropping, dropArrived, dropRotations
	local dropLocName, dropFailures, dropFires = nil, 0, 0
	local dismounts = 0

	-- Santa's Helper (Air) state, kept separate from the truck loop.
	local xaPlanId, xaPhase, xaLastTpKey, xaLastTpAt, xaPickTpAt, xaDropTpAt, xaHoldAt
	local xaDropReadyPlan, xaSafeForSpawnAt
	local xaStartReqs, xaNextStartAt, xaNoStateAt, xaEndAt, xaDespawnAt, xaSpawnAt
	local xaPlanLogAt = 0
	local xmasAircraftList, xmasAircraftIdx, xmasAircraftPending

	local presentsLastPos, presentsLastAt, presentsLogCount = nil, 0, 0

	local function resetPresents()
		presentsLastPos, presentsLastAt = nil, 0
	end

	local function resetXmasAir()
		xaPlanId, xaPhase, xaLastTpKey, xaLastTpAt, xaPickTpAt, xaDropTpAt, xaHoldAt = nil, nil, nil, nil, nil, nil, nil
		xaDropReadyPlan, xaSafeForSpawnAt = nil, nil
		xmasAircraftList, xmasAircraftIdx, xmasAircraftPending = nil, nil, nil
	end

	local function xmasOwnedAircraft()
		local planes, helis, seen = {}, {}, {}
		local okIds, ids = pcall(function() return vehicleData.GetOwnedVehicleIds(plr) end)
		if not okIds or type(ids) ~= 'table' then
			return { CONFIG.fallbackAircraftId, CONFIG.aircraftId }
		end
		local function owned(id)
			for _, v in ipairs(ids) do
				if v == id then return true end
			end
			return false
		end
		local function add(id, forceFirst)
			if type(id) ~= 'string' or seen[id] then return end
			local okCh, chassis = pcall(vehicleUtil.getVehicleChassisType, id)
			if not okCh or not chassis then return end
			local okAir, isAir = pcall(vehicleConstants.isAircraft, chassis)
			if not okAir or not isAir then return end
			seen[id] = true
			if forceFirst or chassis == 'Airplane' then
				planes[#planes + 1] = id
			else
				helis[#helis + 1] = id
			end
		end
		local want = getgenv().DEAircraftId
		if type(want) == 'string' and owned(want) then add(want, true) end
		if owned(CONFIG.fallbackAircraftId) then add(CONFIG.fallbackAircraftId, true) end
		if owned(CONFIG.aircraftId) then add(CONFIG.aircraftId, true) end
		for _, id in ipairs(ids) do add(id) end
		local list = {}
		for _, id in ipairs(planes) do list[#list + 1] = id end
		for _, id in ipairs(helis) do list[#list + 1] = id end
		if #list == 0 then
			list[1] = CONFIG.fallbackAircraftId
			list[2] = CONFIG.aircraftId
		end
		return list
	end

	local function xmasEnsureAircraft()
		if not xmasAircraftList or #xmasAircraftList == 0 then
			xmasAircraftList = xmasOwnedAircraft()
			xmasAircraftIdx = 1
			dbg('air: aircraft candidates=%s', table.concat(xmasAircraftList, ', '))
		end
		if not xmasAircraftIdx or xmasAircraftIdx > #xmasAircraftList then
			xmasAircraftIdx = 1
		end
		return xmasAircraftList[xmasAircraftIdx]
	end

	local function xmasNextAircraft()
		xmasEnsureAircraft()
		xmasAircraftIdx = ((xmasAircraftIdx or 1) % #xmasAircraftList) + 1
		return xmasAircraftList[xmasAircraftIdx]
	end

	local function xmasIsOwnedAircraft(id)
		xmasEnsureAircraft()
		for _, a in ipairs(xmasAircraftList) do
			if a == id then return true end
		end
		return false
	end

	local function reset()
		curTarget, curLoc, curPhase, lastTick, lastFire, progressAt, lastTp, lastState =
			nil, nil, nil, nil, nil, nil, nil, nil
		stuckKey, stuckSince, stuckSig = nil, nil, nil
		dropTarget, dropStart, dropItems, dropDropping, dropArrived, dropRotations = nil, nil, nil, nil, nil, nil
	end

	local function progress()
		lastGoodAt = tick()
	end

	local function pickTrailer(vehicleId)
		local okEnabled, enabled = pcall(towablesUtil.GetEnabledTowables)
		if not okEnabled or type(enabled) ~= 'table' then return nil end

		local best, bestCap = nil, -1

		for id, v in pairs(enabled) do
			local cap = v.CargoCapacity or 0
			if v.ChassisType == 'Generic' and cap > bestCap then
				local okU, unlocked = pcall(towablesData.IsTowableUnlocked, plr, id)
				local okF, free = pcall(towablesUtil.IsTowableFree, id)
				local usable = (okU and unlocked) or (okF and free) or v.IsFree == true or v.IsFree == 'true'

				if usable then
					local okC, can = pcall(towablesUtil.CanVehicleTowTowable, vehicleId, id, plr)
					if okC and can then
						best, bestCap = id, cap
					end
				end
			end
		end

		return best
	end

	local function scanVehicle()
		-- Hard-lock to the configured truck. Never pick another vehicle even
		-- if the truck is missing from the owned list: we still fire the Spawn
		-- request for it and let the server decide, and log what comes back.
		local truckId = CONFIG.truckId
		local towable = pickTrailer(truckId)
		if not towable then
			log('%s cannot tow any usable trailer, using truck without trailer', truckId)
		end
		return { vehicle = truckId, towable = towable }
	end

	local function setupVehicle(hum, state)
		if not carId then
			local found = scanVehicle()
			if found then
				carId, trailerId = found.vehicle, found.towable
				log('using truck %s with trailer %s', tostring(carId), tostring(trailerId))
			elseif not lastScan or tick() - lastScan > CONFIG.rescanDelay then
				lastScan = tick()
				log('no matching truck/trailer yet, retrying in %ds', CONFIG.rescanDelay)
			end
		end

		if not carId then
			if hum.SeatPart then
				clearHover()
				hum.Sit = false
				hum.Jump = true
				return false
			end
			return true
		end

		local model = vehicleUtil.GetPlayerSpawnedVehicle(plr)
		local carType = model and model:FindFirstChild('CarType')

		if not carType or carType.Value ~= carId then
			if state and ((state.ItemsCarried or 0) > 0 or state.IsDropping) then return false end
			if not spawnAt or tick() - spawnAt > CONFIG.spawnRetry then
				clearHover()
				spawnAt, trailerAt = tick(), nil
				-- Only ever request the configured truck.
				RS.Remotes.VehicleEvent:FireServer('Spawn', carId)
			end
			return false
		end

		local car = vehicleUtil.getPlayerData(plr)
		if not car or car.Model ~= model then
			clearHover()
			local seat = model:FindFirstChild('VehicleSeat')
			if seat and not seat.Occupant then seat:Sit(hum) end
			return false
		end

		local trailer = towablesUtil.GetAttachedTrailerFromVehicle(model)
		if trailerId and (not trailer or trailer:GetAttribute('TowableId') ~= trailerId) then
			if state and ((state.ItemsCarried or 0) > 0 or state.IsDropping) then return false end
			if not trailerAt or tick() - trailerAt > CONFIG.trailerRetry then
				clearHover()
				trailerAt = tick()
				local ok, res, msg = pcall(towables.AttemptToSpawnTowable, trailerId)
				if not ok then
					log('trailer error: %s', tostring(res))
				elseif res ~= true then
					log('trailer spawn refused: %s', tostring(msg))
				else
					log('trailer spawned: %s', tostring(trailerId))
				end
			end
			return false
		end

		return true
	end

	local function flatCF(cf)
		local _, yaw, _ = cf:ToEulerAnglesYXZ()
		return CFrame.new(cf.X, cf.Y, cf.Z) * CFrame.Angles(0, yaw, 0)
	end

	local function hitchPose(trailer, carModel)
		local carHitch = carModel:FindFirstChild('TrailerHitch', true)
		local trHitch = trailer:FindFirstChild('TrailerHitch', true)
		if not carHitch or not trHitch then return nil end
		return flatCF(carHitch.CFrame) * trHitch.CFrame:ToObjectSpace(trailer:GetPivot())
	end

	local function tp(cf)
		local char = plr.Character
		if not char then return false end

		local car = vehicleUtil.getPlayerData(plr)
		local chassis = vehicles.getActiveChassisController()

		if car and car.Model and car.WeightPart then
			if not car.Model.Parent or not car.WeightPart.Parent then return false end

			local trailer = towablesUtil.GetAttachedTrailerFromVehicle(car.Model)
			local hum = char:FindFirstChildOfClass('Humanoid')
			local seatOffset = hum and hum.SeatPart
				and hum.SeatPart.CFrame:ToObjectSpace(car.WeightPart.CFrame) or nil

			if tpYaw ~= 0 then
				local spin = CFrame.Angles(0, tpYaw, 0)
				cf = CFrame.new(cf.Position) * spin
			end
			if seatOffset then
				cf = cf * seatOffset
			end

			if chassis then chassis.Teleporting = true end
			task.defer(function()
				if chassis then chassis.Teleporting = false end
			end)

			pcall(function() tpGuard.AuthorizeNextTeleport() end)
			car.Model.PrimaryPart = car.WeightPart
			car.Model:SetPrimaryPartCFrame(cf)
			if trailer and trailer.Parent then
				local dest = hitchPose(trailer, car.Model)
				if not dest then
					dest = cf * car.WeightPart.CFrame:ToObjectSpace(trailer:GetPivot())
				end
				trailer:PivotTo(dest)
			end
			car.WeightPart.Anchored = false
			clearHover()

			hover = Instance.new('BodyVelocity')
			hover.MaxForce = Vector3.new(1e9, 1e9, 1e9)
			hover.Velocity = Vector3.zero
			hover.Parent = car.WeightPart
			hoverPart = car.WeightPart

			for _, model in ipairs({ car.Model, trailer }) do
				if model then
					for _, v in ipairs(model:GetDescendants()) do
						if v:IsA('BasePart') then
							v.AssemblyLinearVelocity = Vector3.zero
							v.AssemblyAngularVelocity = Vector3.zero
						end
					end
				end
			end
		else
			local hum = char:FindFirstChildOfClass('Humanoid')
			if hum and hum.SeatPart then return false end
			char:PivotTo(cf)

			local hrp = char:FindFirstChild('HumanoidRootPart')
			if hrp then
				clearHover()
				hover = Instance.new('BodyVelocity')
				hover.MaxForce = Vector3.new(1e9, 1e9, 1e9)
				hover.Velocity = Vector3.zero
				hover.Parent = hrp
				hoverPart = hrp
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
			end
		end

		return true
	end

	-- stuck at pickup/sell: get out of the truck, leave the circle, walk back
	-- in on foot, only get back in the truck once the spot is actually taking,
	-- otherwise walk out and back in again (up to 3 tries)
	local function dismountReset(targetPos, checkTaking)
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass('Humanoid')
		local hrp = char and char:FindFirstChild('HumanoidRootPart')
		if not hum or not hrp or hum.Health <= 0 then return end

		clearHover()

		local radius = deliveryUtil.GetPickupRadius()

		-- get out of the truck
		if hum.SeatPart then
			hum.Sit = false
			hum.Jump = true
		end
		task.wait(0.4)

		local function refreshChar()
			char = plr.Character
			hum = char and char:FindFirstChildOfClass('Humanoid')
			hrp = char and char:FindFirstChild('HumanoidRootPart')
			return hum and hrp and hum.Health > 0
		end

		local function walkIn()
			local inPos = targetPos + Vector3.new(0, 3, 0)
			local t0 = tick()
			while alive() and tick() - t0 < 8 do
				if not refreshChar() then return false end
				if hum.SeatPart then return true end
				if (hrp.Position - inPos).Magnitude < math.max(4, radius * 0.5) then return true end
				hum:MoveTo(inPos)
				task.wait(0.4)
			end
			return refreshChar() and (hrp.Position - targetPos).Magnitude <= radius
		end

		local car = vehicleUtil.getPlayerData(plr)
		local model = car and car.Model
		local seat = model and model:FindFirstChild('VehicleSeat', true)

		local seated = false
		for attempt = 1, 3 do
			if not alive() then return end
			if not refreshChar() then return end

			-- step out of the circle, on the side we came from
			local dir = hrp.Position - targetPos
			dir = Vector3.new(dir.X, 0, dir.Z)
			if dir.Magnitude < 1 then dir = Vector3.new(1, 0, 0) end
			local outPos = targetPos + dir.Unit * (radius + 6) + Vector3.new(0, 3, 0)
			char:PivotTo(CFrame.new(outPos))
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			task.wait(0.3)

			-- walk back into the circle on foot
			local baseState = delivery.GetCurrentDeliveryState()
			local baseItems = baseState and baseState.ItemsCarried or 0
			if not walkIn() then return end

			-- only get back in the truck once the spot is actually taking
			local taking = false
			local t0 = tick()
			while alive() and tick() - t0 < 5 do
				if checkTaking(baseItems) then
					taking = true
					break
				end
				task.wait(0.3)
			end

			if taking then
				-- get back in the truck directly
				local stNow = delivery.GetCurrentDeliveryState()
				if seat and seat.Parent and not seat.Occupant then
					pcall(function() seat:Sit(hum) end)
				end
				task.wait(0.5)
				dismounts += 1
				dbg('dismount reset #%d try %d: pickup took, seated=%s items=%s',
					dismounts, attempt, tostring(hum.SeatPart ~= nil),
					tostring(stNow and stNow.ItemsCarried))
				seated = true
				break
			end

			dbg('dismount try %d: pickup still not taking, walking out and back in again', attempt)
			task.wait(0.5)
		end

		if seated then
			dbg('dismount reset #%d done', dismounts)
		else
			dbg('dismount reset: spot never took after 3 tries, letting the loop retry')
		end
	end

	local function getLoc(pos, skipLast, towing)
		local loc, dist
		for _, v in ipairs(CS:GetTagged('DeliveryLocation')) do
			if v:IsA('BasePart') and v.Parent
				and (towing == nil or deliveryUtil.IsLocationAllowedForTrailer(v, towing)) then
				if not skipLast or not deliveryUtil.IsLastDeliveryLocation(plr, v) then
					local d = (v.Position - pos).Magnitude
					if not dist or d < dist then loc, dist = v, d end
				end
			end
		end
		return loc
	end

	local hb = RunService.Heartbeat:Connect(function()
		if not alive() then return end
		local char = plr.Character
		local hrp = char and char:FindFirstChild('HumanoidRootPart')
		local hum = char and char:FindFirstChildOfClass('Humanoid')

		if hoverPart and (not hoverPart.Parent or not hrp or plr:GetAttribute('JobId') ~= CONFIG.jobName
			or (hoverPart ~= hrp and (not hum or not hum.SeatPart))) then
			clearHover()
		end

		if hum and hover and hover.Parent == hrp then
			hum:ChangeState(Enum.HumanoidStateType.Freefall)
		end
	end)

	local completed = RS.Remotes.DeliveryCompleted.OnClientEvent:Connect(function(result)
		if result and result.DeliveryTypeId and tostring(result.DeliveryTypeId):sub(1, 3) == 'Air' then
			if result.BelowMinCutoff then
				xmasCutoffMargin = math.min(xmasCutoffMargin + 8, 60)
				dbg('air completion BELOW CUTOFF: type=%s items=%s elapsed=%.1f margin->%d',
					tostring(result.DeliveryTypeId), tostring(result.ItemsDelivered),
					tonumber(result.TimeElapsed) or 0, xmasCutoffMargin)
			elseif not result.FailureReason then
				xmasDelivered += 1
				dbg('air delivered #%d: type=%s items=%s reward=%s elapsed=%.1f',
					xmasDelivered, tostring(result.DeliveryTypeId), tostring(result.ItemsDelivered),
					tostring(result.CashReward), tonumber(result.TimeElapsed) or 0)
			end
		end
		if result and result.FailureReason then
			log('delivery failed: %s', tostring(result.FailureReason))
			dbg('delivery failed: reason=%s accepted=%s items=%s',
				tostring(result.FailureReason), tostring(result.Accepted),
				tostring(result.ItemsCarried))
			fails += 1
		else
			progress()
			sells += 1
			local bits = {}
			for k, v in pairs(result or {}) do
				local t = type(v)
				if t == 'number' or t == 'string' or t == 'boolean' then
					table.insert(bits, k .. '=' .. tostring(v))
				end
			end
			dbg('delivery completed #%d: %s', sells, #bits > 0 and table.concat(bits, ' ') or 'no payload')
		end
	end)

	local function step()
		local char = plr.Character
		local hrp = char and char:FindFirstChild('HumanoidRootPart')
		local hum = char and char:FindFirstChildOfClass('Humanoid')

		if char ~= lastChar then
			clearHover()
			reset()
			lastChar = char
			spawnAt, trailerAt, retryAt = nil, nil, nil
		end

		if hrp and hum and hum.Health > 0 then
			if retryAt and tick() < retryAt then return end
			retryAt = nil

			local state = delivery.GetCurrentDeliveryState()
			local jobId = plr:GetAttribute('JobId')

			if jobId ~= lastJobId then
				if jobId == CONFIG.jobName then
					dbg('job acquired (%s) after %d request(s)', tostring(jobId), jobReqN)
				elseif lastJobId == CONFIG.jobName then
					dbg('job lost (now %s)', tostring(jobId))
				end
				lastJobId = jobId
			end

			if jobId ~= CONFIG.jobName then
				local stale = state and ((state.ItemsCarried or 0) > 0 or state.IsDropping)
				if stale and not jobEndFired then
					jobEndFired = true
					dbg('stale cargo without job, ending session')
					RS.Remotes.RequestEndJobSession:FireServer('autoRecover')
				end

				if not jobAt or tick() - jobAt >= CONFIG.jobRetry then
					jobAt = tick()
					jobReqN += 1
					RS.Remotes.RequestStartJobSession:FireServer(CONFIG.jobName, CONFIG.jobHub, CONFIG.jobTier)
					if not jobReqLog or tick() - jobReqLog > 10 then
						jobReqLog = tick()
						dbg('requesting job #%d (jobId=%s state=%s stale=%s)',
							jobReqN, tostring(jobId), tostring(state ~= nil), tostring(stale and true or false))
					end
				end

				clearHover()
				reset()
				setupVehicle(hum, state)
				return
			end

			jobEndFired = false
			jobStartAt = nil

			if state == nil then
				noStateSince = noStateSince or tick()
				if tick() - noStateSince > CONFIG.stateRecover then
					dbg('job active but no delivery state for %ds, restarting it', CONFIG.stateRecover)
					RS.Remotes.RequestEndJobSession:FireServer('stateLost')
					noStateSince = nil
					jobAt = nil
					clearHover()
					reset()
					task.wait(0.5)
					return
				end
			else
				noStateSince = nil
			end

			if not setupVehicle(hum, state) then return end

			local target, phase
			local remaining = state and state.ExpirationTime
				and state.ExpirationTime - workspace:GetServerTimeNow()

			local newRoute = state and (not lastState
				or state.PickupPosition ~= lastState.PickupPosition
				or state.DestinationPosition ~= lastState.DestinationPosition
				or state.DeliveryStartTime ~= lastState.DeliveryStartTime)

			if newRoute then
				curTarget, curLoc, curPhase, lastFire = nil, nil, nil, nil
			end

			if not progressAt or newRoute or (state == nil) ~= (lastState == nil)
				or (state and lastState and (state.ItemsCarried ~= lastState.ItemsCarried
					or state.PackagesRemainingAtPickup ~= lastState.PackagesRemainingAtPickup
					or state.IsPlanned ~= lastState.IsPlanned)) then
				progressAt = tick()
				progress()
			end

			lastState = state

			if state then
				lastTick = nil
				local carried = state.ItemsCarried or 0
				local cap = state.MaxCapacity or carried
				local full = carried >= cap
				local noMore = state.PackagesRemainingAtPickup == 0

				if state.IsDropping or curPhase == 'drop'
					or (carried > 0 and (full or noMore or (remaining and remaining <= 5))) then
					phase = 'drop'
					target = state.DestinationPosition
				else
					phase = 'pickup'
					target = state.PickupPosition
				end
			else
				lastTick = lastTick or tick()
				if tick() - lastTick > 0.25 then
					local car = vehicleUtil.getPlayerData(plr)
					local towing = (car and towablesUtil.GetAttachedTrailerFromVehicle(car.Model) ~= nil) or false
					local loc = getLoc(hrp.Position, true, towing)
					phase = 'new'
					target = loc and loc.Position
				end
			end

			if phase ~= 'drop' and dropTarget then
				dbg('sell end: items=%s left=%s took=%.1fs at %s',
					tostring(state and state.ItemsCarried),
					tostring(state and state.PackagesRemainingAtPickup),
					tick() - (dropStart or tick()), tostring(dropLocName))
				dropTarget = nil
			end

			if target then
				local radius = deliveryUtil.GetPickupRadius()
				local pos = target + Vector3.new(0, math.min(3.5, radius / 2), 0)
				local part = hum.SeatPart or hrp

				if phase == 'drop' and target ~= dropTarget then
					local dloc = getLoc(target)
					dropTarget, dropStart, dropArrived = target, tick(), false
					dropItems = state and state.ItemsCarried or 0
					dropDropping = state and state.IsDropping or false
					dropRotations, dropFires = 0, 0
					dropLocName = dloc and dloc:GetFullName() or '?'
					dbg('sell begin: loc=%s pos=(%.0f, %.0f, %.0f) items=%d cap=%s left=%s ttl=%s',
						dropLocName, target.X, target.Y, target.Z, dropItems,
						tostring(state and state.MaxCapacity),
						tostring(state and state.PackagesRemainingAtPickup),
						remaining and ('%.1fs'):format(remaining) or '?')
				elseif phase == 'drop' and state then
					local items = state.ItemsCarried or 0
					local dropping = state.IsDropping and true or false
					if items ~= dropItems or dropping ~= dropDropping then
						dbg('sell state: items %s->%d dropping %s->%s left=%s',
							tostring(dropItems), items,
							tostring(dropDropping), tostring(dropping),
							tostring(state.PackagesRemainingAtPickup))
						dropItems, dropDropping = items, dropping
					end
				end

				local sig = state and table.concat({
					tostring(state.ItemsCarried),
					tostring(state.PackagesRemainingAtPickup),
					tostring(state.IsDropping),
					tostring(state.PickupPosition),
					tostring(state.DestinationPosition),
				}, '|') or 'none'
				local stallLimit = (phase == 'drop') and 20 or 10

				if target ~= stuckKey or sig ~= stuckSig then
					stuckKey, stuckSig, stuckSince = target, sig, tick()
				elseif tick() - stuckSince > stallLimit then
					stuckKey, stuckSig, stuckSince = target, sig, tick()
					if phase == 'drop' then
						dbg('sell stall %ds at %s (items=%s left=%s), dismount reset',
							stallLimit, tostring(dropLocName),
							tostring(state and state.ItemsCarried),
							tostring(state and state.PackagesRemainingAtPickup))
						if curLoc then
							RS.Remotes.DeliveryLocationLeft:FireServer(curLoc)
						end

						-- selling is taking when items go down (or IsDropping)
						local function sellTaking(baseItems)
							local ok, st = pcall(delivery.GetCurrentDeliveryState)
							if not ok or not st then return false end
							if st.IsDropping then return true end
							return (st.ItemsCarried or 0) < (baseItems or 0)
						end

						dropRotations = (dropRotations or 0) + 1
						dismountReset(target, sellTaking)
						if not alive() then return end
						curTarget, curLoc, lastFire, lastTp = nil, nil, nil, nil
						stuckKey, stuckSig, stuckSince = nil, nil, nil
						progressAt = tick()
						progress()
					else
						dbg('pickup stall %ds (items=%s left=%s), dismount reset',
							stallLimit,
							tostring(state and state.ItemsCarried),
							tostring(state and state.PackagesRemainingAtPickup))
						if curLoc then
							RS.Remotes.DeliveryLocationLeft:FireServer(curLoc)
						end

						-- collecting is taking when items go up (or IsCollecting)
						local function pickupTaking(baseItems)
							local ok, st = pcall(delivery.GetCurrentDeliveryState)
							if not ok or not st then return false end
							if st.IsCollecting then return true end
							return (st.ItemsCarried or 0) > (baseItems or 0)
						end

						dismountReset(target, pickupTaking)
						if not alive() then return end
						curTarget, curLoc, lastFire, lastTp = nil, nil, nil, nil
						stuckKey, stuckSig, stuckSince = nil, nil, nil
						progressAt = tick()
						progress()
					end
				end

				if target ~= curTarget or phase ~= curPhase
					or ((part.Position - pos).Magnitude > radius / 2 and tick() - (lastTp or 0) > 2) then
					if curLoc then RS.Remotes.DeliveryLocationLeft:FireServer(curLoc) end
					if not tp(CFrame.new(pos)) then return end
					curTarget, curPhase, lastTp = target, phase, tick()
					curLoc, lastFire = nil, nil
				end

				if tick() - (lastTp or 0) < 0.5 then return end

				local loc = getLoc(target)
				if loc and (loc.Position - target).Magnitude < 1
					and (part.Position - loc.Position).Magnitude <= radius then
					if loc ~= curLoc then
						progressAt = tick()
					end

					if phase == 'drop' and not dropArrived then
						dropArrived = true
						dbg('sell arrive: loc=%s dist=%.1f radius=%.1f yaw=%d',
							loc:GetFullName(), (part.Position - loc.Position).Magnitude,
							radius, math.deg(tpYaw))
					end

					local timeout = math.max(10, deliveryUtil.GetItemCollectTime(plr) * 3)
					if phase == 'drop' and remaining then
						timeout = math.min(timeout, math.max(2, remaining / 2))
					end

					if loc == curLoc and tick() - progressAt > timeout then
						if phase == 'drop' then
							dbg('sell timeout %.0fs at %s, items=%s dropping=%s left=%s, stepping away',
								timeout, loc:GetFullName(),
								tostring(state and state.ItemsCarried),
								tostring(state and state.IsDropping),
								tostring(state and state.PackagesRemainingAtPickup))
						end
						RS.Remotes.DeliveryLocationLeft:FireServer(loc)
						if not tp(CFrame.new(target + Vector3.new(radius + 8, 3.5, 0))) then return end
						curTarget, curLoc, lastFire = nil, nil, nil
						progressAt, retryAt = tick(), tick() + 0.5
						return
					end

					local busy = state and ((phase == 'drop' and state.IsDropping)
						or (phase ~= 'drop' and state.IsCollecting))

					if loc ~= curLoc or (not busy and tick() - (lastFire or 0) > 2) then
						RS.Remotes.DeliveryLocationInteracted:FireServer(loc)
						if phase == 'drop' then
							dropFires = (dropFires or 0) + 1
							if dropFires <= 3 or dropFires % 5 == 0 then
								dbg('sell interact #%d: loc=%s items=%s dropping=%s busy=%s',
									dropFires, loc.Name,
									tostring(state and state.ItemsCarried),
									tostring(state and state.IsDropping), tostring(busy))
							end
						end
						curLoc, lastFire = loc, tick()
					end
				end
			end
		end
	end

	local noJobSince = tick()
	local lastPoke = tick()
	local wasEnabled = false
	local wasXmasEnabled = false
	local wasPresentsEnabled = false

	local function stepPresents()
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass('Humanoid')
		local root = char and char:FindFirstChild('HumanoidRootPart')
		if not char or not hum or not root or hum.Health <= 0 then
			presentStatus = 'waiting character'
			return
		end
		if not collectibleSpawner or not collectibleSpawner.GetNearestAvailable then
			presentStatus = 'present module unavailable'
			return
		end
		if hum.Sit then
			hum.Sit = false
			hum.Jump = true
			presentStatus = 'dismounting'
			return
		end

		local eventId = CONFIG.presentEvent
		local now = tick()

		if presentsLastPos then
			if now - (presentsLastAt or 0) < CONFIG.presentHold then
				return
			end
			local okCheck, still = pcall(collectibleSpawner.GetNearestAvailable, eventId, presentsLastPos)
			if okCheck and (not still or (still - presentsLastPos).Magnitude > 2.5) then
				presentCollected += 1
				if presentCollected - (presentsLogCount or 0) >= 25 then
					presentsLogCount = presentCollected
					dbg('presents: collected %d', presentCollected)
				end
			end
			presentsLastPos = nil
			root = char:FindFirstChild('HumanoidRootPart') or root
		end

		local okFind, nextPos = pcall(collectibleSpawner.GetNearestAvailable, eventId, root.Position)
		if not okFind or not nextPos then
			presentStatus = 'no presents available, waiting respawn'
			return
		end
		if not alive() then return end

		pcall(function() tpGuard.AuthorizeNextTeleport() end)
		char:PivotTo(CFrame.new(nextPos + Vector3.new(0, 2.5, 0)))
		local moved = char:FindFirstChild('HumanoidRootPart')
		if moved then
			moved.AssemblyLinearVelocity = Vector3.zero
			moved.AssemblyAngularVelocity = Vector3.zero
		end
		presentsLastPos = nextPos
		presentsLastAt = now
		presentStatus = 'collecting presents'
	end

	local function getSantaPad()
		local node = workspace
		for _, name in ipairs({ 'Game', 'Jobs', 'Delivery', 'DeliveryLocations', 'AirDeliveryLocation_Main', 'SantasHelperPad_Main' }) do
			node = node and node:FindFirstChild(name)
		end
		if not node then return nil end
		if node:IsA('BasePart') then return node end
		return node:FindFirstChildWhichIsA('BasePart', true)
	end

	local function airMinCutoff(state)
		local cutoffT = 0
		pcall(function()
			if deliveryUtil.GetTypeMinCutoff then
				cutoffT = tonumber(deliveryUtil.GetTypeMinCutoff(state.DeliveryTypeId)) or 0
			end
		end)
		if cutoffT <= 0 then cutoffT = 20 end
		return cutoffT
	end

	-- Cutoff timer only runs while the aircraft is outside the pickup zone.
	-- Hold close enough to the pickup that terrain is streamed, on dry land
	-- outside both stops' boxes. If no land is found, hold in the sky anchored.
	local function airProbeGround(x, z, model)
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		local ignore = {}
		if model then table.insert(ignore, model) end
		if plr.Character then table.insert(ignore, plr.Character) end
		rp.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(Vector3.new(x, 600, z), Vector3.new(0, -1200, 0), rp)
		if not hit then return nil end
		if hit.Material == Enum.Material.Water then return nil end
		if hit.Position.Y <= 5 then return nil end
		return hit.Position.Y
	end

	local function airHoldPoint(st, pp, dp, model)
		local stops = { st.AirPickup, st.AirDropoff }
		local baseY = math.max(pp.Y, dp.Y, 50)
		local function insideZone(x, z)
			local p = Vector3.new(x, baseY, z)
			for _, stop in ipairs(stops) do
				if stop then
					local ok, inZone = pcall(function()
						return airRunwayUtil.IsInStopZone(stop, p, 250)
					end)
					if ok and inZone then return true end
				end
			end
			return false
		end
		local radii = { 500, 700, 900, 1200, 1500, 1800, 2200 }
		for _, r in ipairs(radii) do
			for step = 0, 15 do
				local ang = step * math.pi / 8
				local x = pp.X + math.cos(ang) * r
				local z = pp.Z + math.sin(ang) * r
				if not insideZone(x, z) then
					local gy = airProbeGround(x, z, model)
					if gy then
						return Vector3.new(x, gy, z), false
					end
				end
			end
		end
		local mid = Vector3.new((pp.X + dp.X) * 0.5, 0, (pp.Z + dp.Z) * 0.5)
		local y = math.max(pp.Y, dp.Y, 80) + 350
		return Vector3.new(mid.X, y, mid.Z), true
	end

	local function airTp(model, weight, target, holdSky)
		local dest
		if holdSky then
			dest = Vector3.new(target.X, target.Y, target.Z)
		else
			local rp = RaycastParams.new()
			rp.FilterType = Enum.RaycastFilterType.Exclude
			local ignore = { model }
			if plr.Character then table.insert(ignore, plr.Character) end
			rp.FilterDescendantsInstances = ignore
			local hit = workspace:Raycast(target + Vector3.new(0, 120, 0), Vector3.new(0, -400, 0), rp)
			local groundY = hit and hit.Position.Y or target.Y
			local resting = 0
			pcall(function()
				local h = aircraftGroundUtil.GetRestingHeight(model, weight)
				if type(h) == 'number' then resting = h end
			end)
			dest = Vector3.new(target.X, groundY + resting + 0.3, target.Z)
		end
		pcall(function() tpGuard.AuthorizeNextTeleport() end)
		model.PrimaryPart = weight
		model:SetPrimaryPartCFrame(CFrame.new(dest))
		for _, v in ipairs(model:GetDescendants()) do
			if v:IsA('BasePart') then
				v.Anchored = holdSky and true or false
				v.AssemblyLinearVelocity = Vector3.zero
				v.AssemblyAngularVelocity = Vector3.zero
			end
		end
		return dest
	end

	local function stepChristmas()
		local char = plr.Character
		local hrp = char and char:FindFirstChild('HumanoidRootPart')
		local hum = char and char:FindFirstChildOfClass('Humanoid')
		if not char or not hrp or not hum or hum.Health <= 0 then
			resetXmasAir()
			xmasStatus = 'no character'
			return
		end

		local jobId = plr:GetAttribute('JobId')
		local state = delivery.GetCurrentDeliveryState()

		if jobId ~= 'Delivery' then
			if jobId ~= nil then
				if tick() - (xaEndAt or 0) > 3 then
					xaEndAt = tick()
					if hum.SeatPart then
						hum.Sit = false
						hum.Jump = true
					end
					RS.Remotes.RequestEndJobSession:FireServer('autoRecover')
					dbg('air: ending other job %s', tostring(jobId))
				end
				xmasStatus = 'ending current job'
				return
			end
			xmasAircraftList, xmasAircraftIdx, xmasAircraftPending = nil, nil, nil
			xaSpawnAt = nil
			if tick() >= (xaNextStartAt or 0) then
				xaNextStartAt = tick() + CONFIG.airStartRetry
				xaStartReqs = (xaStartReqs or 0) + 1
				if hum.SeatPart then
					hum.Sit = false
					hum.Jump = true
					task.wait(0.2)
				end
				local pad = getSantaPad()
				if not pad then
					local ch = plr.Character
					if ch then ch:PivotTo(CFrame.new(CONFIG.santaPadPos)) end
					for _ = 1, 15 do
						task.wait(0.15)
						pad = getSantaPad()
						if pad then break end
					end
				end
				local ch = plr.Character
				if not ch then return end
				local pos = pad and (pad.Position + Vector3.new(0, 4, 0)) or CONFIG.santaPadPos
				ch:PivotTo(CFrame.new(pos))
				local h2 = ch:FindFirstChild('HumanoidRootPart')
				if h2 then
					h2.AssemblyLinearVelocity = Vector3.zero
					h2.AssemblyAngularVelocity = Vector3.zero
				end
				task.wait(0.35)
				RS.Remotes.RequestStartJobSession:FireServer('Delivery', 'jobPad', 'Air')
				dbg('air: start requested #%d pad=%s', xaStartReqs, tostring(pad ~= nil))
			end
			xmasStatus = 'starting Air job'
			return
		end

		if state and tostring(state.DeliveryMode) ~= 'Air' then
			if hum.SeatPart then
				hum.Sit = false
				hum.Jump = true
			end
			if tick() - (xaEndAt or 0) > 2 then
				xaEndAt = tick()
				RS.Remotes.RequestEndJobSession:FireServer('autoRecover')
				dbg('air: ending non-air delivery job')
			end
			xmasStatus = 'ending truck job'
			return
		end

		if not state then
			xaNoStateAt = xaNoStateAt or tick()
			if tick() - xaNoStateAt > CONFIG.stateRecover then
				xaNoStateAt = nil
				xaNextStartAt = tick() + 2
				if hum.SeatPart then
					hum.Sit = false
					hum.Jump = true
				end
				RS.Remotes.RequestEndJobSession:FireServer('stateLost')
				dbg('air: no state for %ds, restarting job', CONFIG.stateRecover)
			end
			xmasStatus = 'waiting delivery state'
			return
		end
		xaNoStateAt = nil

		if tostring(state.DeliveryMode) ~= 'Air' then
			xmasStatus = 'waiting Air mode'
			return
		end

		local model = vehicleUtil.GetPlayerSpawnedVehicle(plr)
		local carType = model and model:FindFirstChild('CarType')
		local modelId = carType and tostring(carType.Value) or nil
		xmasEnsureAircraft()
		if model and not xmasIsOwnedAircraft(modelId) then
			if tick() - (xaDespawnAt or 0) > 2 then
				xaDespawnAt = tick()
				pcall(function() vehicles.DespawnVehicle() end)
				dbg('air: despawn other vehicle %s', tostring(modelId))
			end
			xmasStatus = 'swapping aircraft'
			return
		end
		if not model then
			if hum.SeatPart then
				hum.Sit = false
				hum.Jump = true
			end
			-- Never respawn the aircraft in water or at a dead hold spot:
			-- bring the character back to the Santa pad first.
			local pad = getSantaPad()
			local safePos = pad and (pad.Position + Vector3.new(0, 4, 0)) or CONFIG.santaPadPos
			local rootNow = char:FindFirstChild('HumanoidRootPart')
			if rootNow then
				local flatDist = Vector2.new(rootNow.Position.X - safePos.X, rootNow.Position.Z - safePos.Z).Magnitude
				if flatDist > 25 or rootNow.Position.Y < safePos.Y - 15 then
					local okPivot = pcall(function() char:PivotTo(CFrame.new(safePos)) end)
					if okPivot then
						local r2 = char:FindFirstChild('HumanoidRootPart')
						if r2 then
							r2.AssemblyLinearVelocity = Vector3.zero
							r2.AssemblyAngularVelocity = Vector3.zero
						end
						xaSafeForSpawnAt = tick()
						dbg('air: moved character to pad for respawn (was %.0f,%.0f,%.0f)',
							rootNow.Position.X, rootNow.Position.Y, rootNow.Position.Z)
						xmasStatus = 'moving to pad for respawn'
						return
					end
				end
			end
			if xaSafeForSpawnAt and tick() - xaSafeForSpawnAt < 0.6 then
				xmasStatus = 'stabilizing at pad'
				return
			end
			if tick() - (xaSpawnAt or 0) > CONFIG.airSpawnRetry then
				local target = xmasEnsureAircraft()
				if xmasAircraftPending and xmasAircraftPending == target then
					local nextId = xmasNextAircraft()
					dbg('air: spawn timeout for %s, trying %s', tostring(target), tostring(nextId))
					target = nextId
				end
				xaSpawnAt = tick()
				xmasAircraftPending = target
				xaDropReadyPlan, xaLastTpKey, xaHoldAt = nil, nil, nil
				RS.Remotes.VehicleEvent:FireServer('Spawn', target)
				dbg('air: spawn %s requested at (%.0f,%.0f,%.0f)', target, safePos.X, safePos.Y, safePos.Z)
			end
			xmasStatus = 'spawning aircraft'
			return
		end
		xaDespawnAt, xaSpawnAt, xaSafeForSpawnAt = nil, nil, nil
		xmasAircraftPending = nil

		local weight = model:FindFirstChild('Weight')
		if not weight then
			xmasStatus = 'aircraft missing weight'
			return
		end
		local seat = model:FindFirstChild('VehicleSeat', true) or model:FindFirstChildWhichIsA('VehicleSeat', true)
		if not hum.SeatPart or not hum.SeatPart:IsDescendantOf(model) then
			if seat and not seat.Occupant then
				pcall(function() seat:Sit(hum) end)
				dbg('air: seated in aircraft')
			end
			xmasStatus = 'seating aircraft'
			return
		end

		local now = workspace:GetServerTimeNow()
		local planId = state.PlanId
		local carried = state.ItemsCarried or 0
		local cap = state.MaxCapacity or 4
		local dropping = state.IsDropping == true
		local collecting = state.IsCollecting == true

		if planId ~= xaPlanId then
			xaPlanId = planId
			xaPhase = nil
			xaLastTpKey, xaPickTpAt, xaDropTpAt, xaHoldAt = nil, nil, nil, nil
			xaDropReadyPlan = nil
			dbg('air: plan=%s type=%s pickup=%s drop=%s', tostring(planId),
				tostring(state.DeliveryTypeId),
				tostring(state.AirPickup and state.AirPickup.DisplayName),
				tostring(state.AirDropoff and state.AirDropoff.DisplayName))
		end

		if not state.AirPickup or not state.AirDropoff then
			xmasStatus = 'waiting route data'
			return
		end

		local cutoffWait = airMinCutoff(state) + xmasCutoffMargin
		local pickPos = airRunwayUtil.GetTargetPosition(state.AirPickup, false)
		local dropPos = airRunwayUtil.GetTargetPosition(state.AirDropoff, true)

		if dropping or xaDropReadyPlan == planId then
			xaPhase = 'drop'
		elseif carried >= cap then
			xaPhase = 'away'
		else
			xaPhase = 'pickup'
		end

		if xaPhase == 'pickup' then
			local key = ('pickup|%s'):format(tostring(planId))
			local needTp = xaLastTpKey ~= key
			if not needTp and carried < cap and not collecting and now - (xaPickTpAt or 0) > 3 then
				needTp = true
			end
			if needTp and now - (xaLastTpAt or 0) > 1.5 then
				local dest = airTp(model, weight, pickPos)
				xaLastTpKey = key
				xaPickTpAt = now
				xaLastTpAt = now
				dbg('air: tp pickup plan=%s dest=(%.0f,%.0f,%.0f) %s',
					tostring(planId), dest.X, dest.Y, dest.Z,
					tostring(state.AirPickup.DisplayName))
			end
			xmasStatus = ('loading %d/%d'):format(carried, cap)
			return
		end

		if xaPhase == 'away' then
			local key = ('away|%s'):format(tostring(planId))
			if xaLastTpKey ~= key then
				if now - (xaLastTpAt or 0) > 1.5 then
					local hold, holdSky = airHoldPoint(state, pickPos, dropPos, model)
					local dest = airTp(model, weight, hold, holdSky)
					xaLastTpKey = key
					xaHoldAt = now
					xaLastTpAt = now
					dbg('air: tp hold plan=%s carried=%d/%d dest=(%.0f,%.0f,%.0f) sky=%s cutoff=%d',
						tostring(planId), carried, cap, dest.X, dest.Y, dest.Z, tostring(holdSky), cutoffWait)
				end
				xmasStatus = 'leaving pickup zone'
				return
			end
			local heldFor = now - (xaHoldAt or now)
			if heldFor < cutoffWait then
				xmasStatus = ('holding cutoff %ds'):format(math.ceil(cutoffWait - heldFor))
				return
			end
			xaDropReadyPlan = planId
			xaPhase = 'drop'
		end

		if xaPhase == 'drop' then
			local key = ('drop|%s'):format(tostring(planId))
			local needTp = xaLastTpKey ~= key
			if not needTp and not dropping and carried > 0 and now - (xaDropTpAt or 0) > 4 then
				needTp = true
			end
			if needTp and now - (xaLastTpAt or 0) > 1.5 then
				local dest = airTp(model, weight, dropPos)
				xaLastTpKey = key
				xaDropTpAt = now
				xaLastTpAt = now
				dbg('air: tp drop plan=%s el=%.1f dest=(%.0f,%.0f,%.0f) %s',
					tostring(planId), now - (state.DeliveryStartTime or now), dest.X, dest.Y, dest.Z,
					tostring(state.AirDropoff.DisplayName))
			end
			xmasStatus = dropping
				and ('dropping %d/%d'):format(state.ItemsDropped or 0, carried)
				or ('drop zone %d/%d'):format(carried, cap)
			return
		end
	end

	while alive() and task.wait(0.1) do
		if updateHud then
			local okUi, errUi = pcall(updateHud)
			if not okUi then
				getgenv().DEFarmUiErr = tostring(errUi)
			end
		end

		if tick() - lastPoke > 300 then
			lastPoke = tick()
			pokeClient()
		end

		if tick() - lastStatusAt > 60 then
			lastStatusAt = tick()
			local st = delivery.GetCurrentDeliveryState()
			dbg('status: cash=%s job=%s items=%s left=%s sells=%d failed=%d angle=%d dismounts=%d',
				tostring(readCash()), tostring(plr:GetAttribute('JobId')),
				tostring(st and st.ItemsCarried), tostring(st and st.PackagesRemainingAtPickup),
				sells, fails, math.deg(tpYaw), dismounts)
		end

		if presentsEnabled then
			if not wasPresentsEnabled then
				wasPresentsEnabled = true
				wasEnabled = false
				wasXmasEnabled = false
				resetPresents()
				resetXmasAir()
				reset()
				clearHover()
				lastChar = nil
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
				xaNextStartAt, xaNoStateAt, xaEndAt, xaDespawnAt, xaSpawnAt = nil, nil, nil, nil, nil
				presentCollected = 0
				presentsLogCount = 0
				presentStatus = 'starting present hunt'
				dbg('presents: start event=%s', CONFIG.presentEvent)
			end

			local ok, err = pcall(stepPresents)
			if not ok then
				resetPresents()
				log('present loop error: %s', tostring(err))
				task.wait(0.5)
			end
		elseif christmasEnabled then
			if wasPresentsEnabled then
				wasPresentsEnabled = false
				resetPresents()
				presentStatus = 'idle'
				wasEnabled = false
			end
			if not wasXmasEnabled then
				wasXmasEnabled = true
				wasEnabled = false
				resetXmasAir()
				reset()
				clearHover()
				lastChar = nil
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
				xaNextStartAt, xaNoStateAt, xaEndAt, xaDespawnAt, xaSpawnAt = nil, nil, nil, nil, nil
			end

			local ok, err = pcall(stepChristmas)
			if not ok then
				resetXmasAir()
				log('air loop error: %s', tostring(err))
				task.wait(1)
			end
		elseif farmEnabled then
			if wasPresentsEnabled then
				wasPresentsEnabled = false
				resetPresents()
				presentStatus = 'idle'
				wasEnabled = false
			end
			if wasXmasEnabled then
				wasXmasEnabled = false
				wasEnabled = false
				resetXmasAir()
				reset()
				clearHover()
				lastChar = nil
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
				noJobSince, lastGoodAt, lastPoke = tick(), tick(), tick()
			end
			if not wasEnabled then
				wasEnabled = true
				reset()
				clearHover()
				lastChar = nil
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
				noJobSince, lastGoodAt, lastPoke = tick(), tick(), tick()
			end

			local ok, err = pcall(step)
			if not ok then
				reset()
				clearHover()
				log('loop error: %s', tostring(err))
				task.wait(1)
			end

			if not alive() then break end

			if plr:GetAttribute('JobId') == CONFIG.jobName then
				noJobSince = tick()
			elseif tick() - noJobSince > CONFIG.noJobRecover then
				recoveries += 1
				dbg('no job for %ds (jobId=%s), asking again', CONFIG.noJobRecover,
					tostring(plr:GetAttribute('JobId')))
				reset()
				clearHover()
				jobAt = nil
				noJobSince = tick()
				lastGoodAt = tick()
			end

			if tick() - lastGoodAt > CONFIG.stallRecover then
				recoveries += 1
				dbg('no progress for %ds (job=%s items=%s), resetting', CONFIG.stallRecover,
					tostring(plr:GetAttribute('JobId')),
					tostring(delivery.GetCurrentDeliveryState() and delivery.GetCurrentDeliveryState().ItemsCarried))
				reset()
				clearHover()
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
				lastGoodAt = tick()
				task.wait(2)
			end
		else
			wasXmasEnabled = false
			if wasPresentsEnabled then
				wasPresentsEnabled = false
				resetPresents()
				presentStatus = 'idle'
				wasEnabled = false
				reset()
				clearHover()
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
			end
			if wasEnabled then
				wasEnabled = false
				reset()
				clearHover()
				jobAt, spawnAt, trailerAt, retryAt = nil, nil, nil, nil
			end
			noJobSince, lastGoodAt = tick(), tick()
		end
	end

	hb:Disconnect()
	completed:Disconnect()
	clearHover()
	pcall(function() idleConn:Disconnect() end)
	if getgenv().DEFarmIdleConn == idleConn then
		getgenv().DEFarmIdleConn = nil
	end
	log('stopped')
end

updateHud = startHud()

task.spawn(function()
	local ok, err = pcall(main)
	if not ok then
		warn('[farm] fatal: ' .. tostring(err))
	end
end)
