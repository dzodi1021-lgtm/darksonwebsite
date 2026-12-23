-- Driving Empire — Retro Race solo autofarm
-- Runs the EmpireBay solo arcade race with the game's built-in autopilot, waits for the
-- server payout, restarts the race and repeats. Claims the Winter Retro Racer at 10/10.
-- HUD: Fluent. Console stays quiet; debug goes to retrofarm-debug.log.

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local plr = Players.LocalPlayer

local CONFIG = {
	tick = 0.15,
	openRetry = 4,
	startRetry = 1.5,
	restartRetry = 1.0,
	payoutTimeout = 12,
	finishSettle = 1.6,
	cooldownCap = 120,
	stuckTimeout = 240,
	winterRefresh = 1.0,
	hudRefresh = 0.25,
	logFile = "retrofarm-debug.log",
	logLimit = 20000,
}

-- file-only debug log ---------------------------------------------------------
local fileOk = false
local logLines = 0
do
	if writefile then
		local ok = pcall(function()
			writefile(CONFIG.logFile, ("=== retrorace farm %s ===\n"):format(os.date("%Y-%m-%d %H:%M:%S")))
		end)
		fileOk = ok
	end
end

local function log(fmt, ...)
	if not fileOk or logLines >= CONFIG.logLimit then return end
	logLines = logLines + 1
	pcall(appendfile, CONFIG.logFile, ("%s %s\n"):format(os.date("%H:%M:%S"), fmt:format(...)))
end

-- clean previous instance -----------------------------------------------------
local previousStop = getgenv().DERetroFarmStop
if type(previousStop) == "function" then
	pcall(previousStop)
end
pcall(function()
	local staleHud = getgenv().DERetroFarmHud
	if staleHud then
		staleHud:Destroy()
		getgenv().DERetroFarmHud = nil
	end
end)

local function requireModule(path)
	local node = RS
	for part in path:gmatch("[^%.]+") do
		node = node and node:FindFirstChild(part)
		if not node then error("missing module: " .. path, 0) end
	end
	return require(node)
end

local Controller = requireModule("Modules.Client.RetroRace.RetroRaceController")
local Demo = requireModule("Modules.Client.RetroRace.Race.RetroRaceDemo")
local UIController = requireModule("Modules.Client.RetroRace.RetroRaceUIController")
local Winterfest = nil
pcall(function()
	Winterfest = requireModule("Modules.Client.LiveOps.Winterfest2026.Winterfest2026RetroRacerController")
end)

local GEN = (getgenv().DERetroFarmGen or 0) + 1
getgenv().DERetroFarmGen = GEN

local function alive()
	return getgenv().DERetroFarmGen == GEN
end

-- state -----------------------------------------------------------------------
local farmEnabled = true
local autoOpen = true

local state = "starting"
local detail = "loading Retro Race modules"
local sessionStart = os.clock()
local lastHudAt = 0
local lastWinterAt = 0

local racesFinished = 0
local paidRaces = 0
local rejectedCount = 0
local cooldownCount = 0
local payoutCash = 0
local payoutPresents = 0
local lastPayoutText = "none"

local winterCount = nil
local winterGoal = nil
local winterOwned = false
local winterReady = false
local claimTried = false
local claimRetryAt = 0

local finishSince = nil
local payoutHandled = false
local lastOpenTry = 0
local lastStartTry = 0
local lastRestartTry = 0

-- built-in autopilot hook -----------------------------------------------------
local wrapper

local function uninstallHook()
	local slot = getgenv().DERetroDemoHook
	if slot and slot.wrapper == wrapper then
		if Demo.Step == wrapper then
			Demo.Step = slot.orig
		end
		getgenv().DERetroDemoHook = nil
	end
	if getgenv().DERetroForceAuto == GEN then
		getgenv().DERetroForceAuto = nil
	end
end

do
	local stale = getgenv().DERetroDemoHook
	if stale and stale.wrapper and Demo.Step == stale.wrapper then
		Demo.Step = stale.orig
	end
	getgenv().DERetroDemoHook = nil

	local origStep = Demo.Step
	wrapper = function(demo, ...)
		if getgenv().DERetroForceAuto == GEN and not demo.IsMatch then
			demo.IsAttractMode = true
		end
		return origStep(demo, ...)
	end
	Demo.Step = wrapper
	getgenv().DERetroDemoHook = { orig = origStep, wrapper = wrapper }
	getgenv().DERetroForceAuto = GEN
end

local function setFarmEnabled(value)
	farmEnabled = not not value
	getgenv().DERetroForceAuto = farmEnabled and GEN or nil
end

-- formatting / cash -----------------------------------------------------------
local function fmt(n)
	local s = tostring(math.floor(math.abs(n) + 0.5))
	local k
	repeat s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0
	if n < 0 then s = "-" .. s end
	return s
end

local function fmtTime(sec)
	sec = math.max(0, math.floor(sec))
	local h = math.floor(sec / 3600)
	local m = math.floor((sec % 3600) / 60)
	local s = sec % 60
	if h > 0 then
		return ("%d:%02d:%02d"):format(h, m, s)
	end
	return ("%02d:%02d"):format(m, s)
end

local function parseMoney(text)
	if type(text) ~= "string" or text == "" then return nil end
	text = text:gsub("[%s,$]", "")
	local suffix = text:sub(-1)
	local mult = 1
	if suffix == "K" then
		mult, text = 1e3, text:sub(1, -2)
	elseif suffix == "M" then
		mult, text = 1e6, text:sub(1, -2)
	elseif suffix == "B" then
		mult, text = 1e9, text:sub(1, -2)
	elseif suffix == "T" then
		mult, text = 1e12, text:sub(1, -2)
	end
	local num = tonumber(text)
	if not num then return nil end
	return num * mult
end

local function readCash()
	local gui = plr:FindFirstChild("PlayerGui")
	local hud = gui and gui:FindFirstChild("HUD")
	hud = hud and hud:FindFirstChild("HUD")
	local main = hud and hud:FindFirstChild("MainHUD")
	local side = main and main:FindFirstChild("SideHUD")
	local row = side and side:FindFirstChild("BL-Row3")
	local money = row and row:FindFirstChild("Money_KEYSOLE")
	local holder = money and money:FindFirstChild("Holder")
	local label = holder and holder:FindFirstChild("Money")
	if label then
		local v = parseMoney(label.Text)
		if v then return v end
	end
	local ls = plr:FindFirstChild("leaderstats")
	local c = ls and ls:FindFirstChild("Cash")
	if c and type(c.Value) == "number" then
		return c.Value
	end
	return nil
end

local sessionCashBase = nil

-- HUD -------------------------------------------------------------------------
local Fluent = nil
local hudRows = nil
local cleanup

local function notify(title, content, duration)
	if not Fluent then return end
	pcall(function()
		Fluent:Notify({ Title = tostring(title), Content = tostring(content), Duration = duration or 4 })
	end)
end

local function startHud()
	local ok, lib = pcall(function()
		return loadstring(game:HttpGet("https://github.com/dawid-scripts/Fluent/releases/latest/download/main.lua"))()
	end)
	if not ok or not lib then
		getgenv().DERetroFarmUiErr = tostring(lib)
		log("hud load failed: %s", tostring(lib))
		return
	end

	Fluent = lib
	getgenv().DERetroFarmHud = lib

	local Window = lib:CreateWindow({
		Title = "Retro Race Farm",
		SubTitle = "Driving Empire — Solo",
		TabWidth = 90,
		Size = UDim2.fromOffset(380, 300),
		Acrylic = true,
		Theme = "Darker",
		MinimizeKey = Enum.KeyCode.RightControl,
	})

	local FarmTab = Window:AddTab({ Title = "Farm", Icon = "flag" })

	FarmTab:AddToggle(1, {
		Title = "Retro Race autofarm",
		Default = true,
		Callback = function(value)
			if type(value) == "boolean" then
				setFarmEnabled(value)
			end
		end,
	})

	FarmTab:AddToggle(2, {
		Title = "Auto open arcade",
		Default = true,
		Callback = function(value)
			if type(value) == "boolean" then
				autoOpen = value
			end
		end,
	})

	FarmTab:AddButton({
		Title = "Unload script",
		Description = "stop the farm, give control back and remove the HUD",
		Callback = function()
			task.defer(function()
				if cleanup then cleanup() end
			end)
		end,
	})

	local statusRow = FarmTab:AddParagraph({ Title = "starting", Content = "Retro Race autofarm" })
	local racesRow = FarmTab:AddParagraph({ Title = "0 races", Content = "0 paid | 0 rejected" })
	local cashRow = FarmTab:AddParagraph({ Title = "+ 0 $", Content = "0 presents" })
	local retroRow = FarmTab:AddParagraph({ Title = "--/--", Content = "Winter Retro Racer" })
	local timeRow = FarmTab:AddParagraph({ Title = "00:00", Content = "session time" })

	local DiscordTab = Window:AddTab({ Title = "Discord", Icon = "message-circle" })
	DiscordTab:AddParagraph({
		Title = "Join the Discord",
		Content = "https://discord.gg/ZmTvbWstZc",
	})
	DiscordTab:AddButton({
		Title = "Join Discord",
		Description = "copy the invite link to your clipboard",
		Callback = function()
			local link = "https://discord.gg/ZmTvbWstZc"
			local copied = pcall(function() setclipboard(link) end)
			notify("Discord", copied and "Invite link copied to clipboard" or link, 4)
		end,
	})

	pcall(function() Window:SelectTab(1) end)

	hudRows = {
		status = statusRow,
		races = racesRow,
		cash = cashRow,
		retro = retroRow,
		time = timeRow,
	}
end

local function updateHud()
	if not Fluent or not hudRows then return end
	local now = os.clock()
	if now - lastHudAt < CONFIG.hudRefresh then return end
	local statusRow = hudRows.status
	if not statusRow or not statusRow.Frame or not statusRow.Frame.Parent then return end
	lastHudAt = now

	local sub = tostring(detail or "")
	if lastPayoutText and lastPayoutText ~= "none" then
		sub = (sub ~= "" and (sub .. "  |  ") or "") .. "last payout: " .. lastPayoutText
	end
	statusRow.TitleLabel.Text = tostring(state or "idle")
	statusRow.DescLabel.Text = sub

	hudRows.races.TitleLabel.Text = ("%d races"):format(racesFinished)
	hudRows.races.DescLabel.Text = ("%d paid  |  %d rejected  |  %d cooldowns"):format(paidRaces, rejectedCount, cooldownCount)

	hudRows.cash.TitleLabel.Text = ("+ %s $"):format(fmt(payoutCash))
	hudRows.cash.DescLabel.Text = ("+ %s presents collected"):format(fmt(payoutPresents))

	if winterCount and winterGoal then
		hudRows.retro.TitleLabel.Text = ("%d/%d"):format(winterCount, winterGoal)
	else
		hudRows.retro.TitleLabel.Text = "--/--"
	end
	local retroDesc = "Winter Retro Racer"
	if winterOwned then
		retroDesc = "Winter Retro Racer — owned"
	elseif winterReady then
		retroDesc = "Winter Retro Racer — claim ready"
	end
	hudRows.retro.DescLabel.Text = retroDesc

	local cashNow = readCash()
	if cashNow and not sessionCashBase then
		sessionCashBase = cashNow
	end
	hudRows.time.TitleLabel.Text = fmtTime(now - sessionStart)
	if sessionCashBase and cashNow then
		hudRows.time.DescLabel.Text = ("session money + %s $"):format(fmt(cashNow - sessionCashBase))
	else
		hudRows.time.DescLabel.Text = "session time"
	end
end

-- winterfest retro racer progress / claim -------------------------------------
local function refreshWinter(now)
	if not Winterfest then return end
	local ok, info = pcall(Winterfest.Get)
	if not ok or type(info) ~= "table" then return end
	winterCount = tonumber(info.Count) or winterCount or 0
	winterGoal = tonumber(info.Goal) or winterGoal or 10
	winterOwned = info.IsOwned == true
	winterReady = info.IsReady == true
	if winterReady and not winterOwned and not claimTried and now >= claimRetryAt then
		claimTried = true
		local okc, claimed = pcall(Winterfest.Claim)
		if okc and claimed then
			winterOwned = true
			log("winter retro racer claimed")
			notify("Retro Racer unlocked", "Winter Retro Racer claimed after 10 race finishes", 6)
		else
			claimTried = false
			claimRetryAt = now + 30
			log("winter claim failed: %s", tostring(claimed))
		end
	end
end

-- payout / race flow ----------------------------------------------------------
local function recordPayout(res)
	local status = tostring(res.PayoutStatus)
	local amount = tonumber(res.PayoutAmount) or 0
	local presents = tonumber(res.PayoutPresents) or 0
	local cooldown = tonumber(res.CooldownSeconds) or 0
	racesFinished = racesFinished + 1
	if status == "Granted" then
		paidRaces = paidRaces + 1
		payoutCash = payoutCash + amount
		payoutPresents = payoutPresents + presents
		lastPayoutText = ("+%s $ / +%s presents"):format(fmt(amount), fmt(presents))
		notify(("Race %d complete"):format(racesFinished), ("+%s $  |  +%s presents"):format(fmt(amount), fmt(presents)), 4)
		log("payout granted race=%d amount=%.0f presents=%.0f", racesFinished, amount, presents)
	elseif status == "Cooldown" then
		cooldownCount = cooldownCount + 1
		lastPayoutText = ("cooldown %ds"):format(cooldown)
		log("payout cooldown race=%d cooldown=%d", racesFinished, cooldown)
	else
		rejectedCount = rejectedCount + 1
		lastPayoutText = "rejected"
		log("payout rejected race=%d status=%s", racesFinished, status)
	end
end

local function startSolo(demo)
	local p = demo.Race and demo.Race.Player
	local look = tonumber(p and p.Look) or 1
	local livery = tonumber(p and p.Livery) or 1
	if demo.Phase == "Menu" then
		-- Drop the title overlay and reopen the UI in hidden race state before solo.
		pcall(function()
			UIController.Close()
			UIController.Open(demo, true)
		end)
	end
	local ok, err = pcall(Controller.StartSolo, demo, look, livery)
	if not ok then
		log("StartSolo failed: %s", tostring(err))
	end
	return ok
end

local function restartDemo(demo, now, why)
	if now - lastRestartTry < CONFIG.restartRetry then return false end
	lastRestartTry = now
	local ok, err = pcall(Demo.Restart, demo, false)
	if ok then
		log("race restart (%s)", tostring(why))
		return true
	end
	log("Restart failed: %s", tostring(err))
	return false
end

local function step(now)
	local mode = Controller.GetRenderMode()
	local demo = Controller.GetDemo()

	if mode ~= "Software" or not demo then
		if farmEnabled and autoOpen then
			if now - lastOpenTry >= CONFIG.openRetry then
				lastOpenTry = now
				local ok, err = pcall(Controller.OpenFromCabinet)
				if not ok then log("OpenFromCabinet failed: %s", tostring(err)) end
				log("arcade open requested (mode=%s demo=%s)", tostring(mode), tostring(demo ~= nil))
			end
			state = "opening arcade"
			detail = "waiting for the Retro Race software display"
		else
			state = "idle"
			detail = farmEnabled and "arcade closed — enable auto open" or "farm paused"
		end
		return
	end

	if demo.IsMatch then
		state = "online match"
		detail = "not touching a multiplayer race"
		return
	end

	if not farmEnabled then
		state = "paused"
		detail = "toggle the farm back on — manual control restored"
		return
	end

	local race = demo.Race
	if not race then
		state = "waiting"
		detail = "demo race not ready"
		return
	end

	local phase = demo.Phase
	if phase == "Menu" or phase == "Intro" then
		if now - lastStartTry >= CONFIG.startRetry then
			lastStartTry = now
			log("starting solo from phase=%s", tostring(phase))
			startSolo(demo)
		end
		state = "starting solo"
		detail = "entering the race"
		return
	end

	local rphase = race.Phase
	local player = race.Player

	if rphase == "Finished" or (player and player.FinishTime) then
		if not finishSince then
			finishSince = now
			payoutHandled = false
			log("finish detected raceTime=%.1f", tonumber(race.RaceTime) or 0)
		end

		local elapsed = now - finishSince
		local res = demo.Results
		local status = res and tostring(res.PayoutStatus) or "None"
		local settled = status ~= "None" and status ~= "Pending"

		if not payoutHandled then
			if settled then
				payoutHandled = true
				recordPayout(res)
			elseif elapsed >= CONFIG.payoutTimeout then
				payoutHandled = true
				racesFinished = racesFinished + 1
				rejectedCount = rejectedCount + 1
				lastPayoutText = "timeout — no payout reply"
				log("payout timeout after %.1fs", elapsed)
				notify("Payout timeout", "No server reply — restarting the race", 4)
			end
		end

		if payoutHandled then
			local waitCooldown = false
			if status == "Cooldown" then
				local cd = math.min(tonumber(res and res.CooldownSeconds) or 0, CONFIG.cooldownCap)
				if cd > 0 and elapsed < cd then
					waitCooldown = true
					state = "cooldown"
					detail = ("payout cooldown: %.0fs left"):format(cd - elapsed)
				end
			end
			if not waitCooldown then
				if elapsed >= CONFIG.finishSettle or (tonumber(demo.ResultsSeconds) or 0) >= CONFIG.finishSettle then
					if restartDemo(demo, now, "status=" .. status) then
						finishSince = nil
						payoutHandled = false
						state = "restarting"
						detail = "next race starting"
					else
						state = "restarting"
						detail = "retrying restart"
					end
				else
					state = "results"
					detail = tostring(lastPayoutText or "race finished")
				end
			end
		else
			state = "waiting payout"
			detail = ("finished — waiting for server payout (%.0fs)"):format(elapsed)
		end
		return
	end

	finishSince = nil
	payoutHandled = false

	if rphase == "Racing" then
		local raceTime = tonumber(race.RaceTime) or 0
		if raceTime > CONFIG.stuckTimeout then
			if now - lastStartTry >= 3 then
				lastStartTry = now
				log("race stuck at %.1fs, restarting", raceTime)
				startSolo(demo)
			end
			state = "stalled"
			detail = "race taking too long — restarting"
			return
		end
		local lapsTotal = (race.Track and tonumber(race.Track.Laps)) or 3
		local lapsDone = tonumber(player and player.LapsCompleted) or 0
		local lap = math.min(lapsDone + 1, lapsTotal)
		state = "racing"
		detail = ("lap %d/%d  |  %.0fs  |  AI autopilot"):format(lap, lapsTotal, raceTime)
	elseif rphase == "Countdown" then
		state = "countdown"
		detail = ("lights out in %.1fs"):format(math.max(0, tonumber(race.Countdown) or 0))
	elseif rphase == "Grid" then
		if now - lastStartTry >= CONFIG.startRetry then
			lastStartTry = now
			startSolo(demo)
		end
		state = "grid"
		detail = "starting the race"
	else
		state = tostring(rphase or "waiting")
		detail = ""
	end
end

-- cleanup / exports -----------------------------------------------------------
cleanup = function()
	if getgenv().DERetroFarmGen == GEN then
		getgenv().DERetroFarmGen = GEN + 1
	end
	farmEnabled = false
	uninstallHook()
	if getgenv().DERetroFarmStop == cleanup then
		getgenv().DERetroFarmStop = nil
	end
	local f = getgenv().DERetroFarmHud
	if f then
		pcall(function() f:Destroy() end)
		if getgenv().DERetroFarmHud == f then
			getgenv().DERetroFarmHud = nil
		end
	end
	Fluent = nil
	hudRows = nil
	log("stopped")
end

getgenv().DERetroFarmStop = cleanup
getgenv().DERetroFarmSetEnabled = setFarmEnabled
getgenv().DERetroFarmAutoOpen = function(value)
	autoOpen = not not value
end
getgenv().DERetroFarmStatus = function()
	return {
		state = state,
		detail = detail,
		races = racesFinished,
		paidRaces = paidRaces,
		rejected = rejectedCount,
		cooldowns = cooldownCount,
		cash = payoutCash,
		presents = payoutPresents,
		lastPayout = lastPayoutText,
		winterCount = winterCount,
		winterGoal = winterGoal,
		winterOwned = winterOwned,
		enabled = farmEnabled,
		autoOpen = autoOpen,
		hookInstalled = getgenv().DERetroDemoHook ~= nil and Demo.Step == wrapper,
		renderMode = Controller.GetRenderMode(),
	}
end

local okHud, hudErr = pcall(startHud)
if not okHud then
	getgenv().DERetroFarmUiErr = tostring(hudErr)
	log("hud error: %s", tostring(hudErr))
end

log("started gen=%d", GEN)

task.spawn(function()
	while alive() do
		local now = os.clock()
		local ok, err = pcall(step, now)
		if not ok then
			state = "error"
			detail = tostring(err)
			log("step error: %s", tostring(err))
		end
		if now - lastWinterAt >= CONFIG.winterRefresh then
			lastWinterAt = now
			pcall(refreshWinter, now)
		end
		local okUi, errUi = pcall(updateHud)
		if not okUi then
			getgenv().DERetroFarmUiErr = tostring(errUi)
		end
		task.wait(CONFIG.tick)
	end
end)
