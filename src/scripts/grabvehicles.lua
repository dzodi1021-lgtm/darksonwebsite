local plr = game:GetService('Players').LocalPlayer
local RS = game:GetService('ReplicatedStorage')

local out = {}
local function add(line)
	table.insert(out, line)
end

local vehicleData
do
	local ok, err = pcall(function()
		vehicleData = require(RS.Modules.Shared.DataManager.Data.VehicleData)
	end)
	if not ok or not vehicleData then
		add('cannt load VehicleData module: ' .. tostring(err))
	end
end

if vehicleData then
	local ok, owned = pcall(vehicleData.GetOwnedVehicleIds, plr, true)
	if ok and type(owned) == 'table' then
		table.sort(owned)
		add('owned vehicles (' .. #owned .. '):')
		for _, id in ipairs(owned) do
			add('  - ' .. tostring(id))
		end
	else
		add('GetOwnedVehicleIds failed: ' .. tostring(owned))
		ok, owned = pcall(vehicleData.GetOwnedVehicleIds, plr)
		if ok and type(owned) == 'table' then
			table.sort(owned)
			add('owned vehicles, retry without arg (' .. #owned .. '):')
			for _, id in ipairs(owned) do
				add('  - ' .. tostring(id))
			end
		else
			add('ERROR: retry also failed: ' .. tostring(owned))
		end
	end
end

do
	local ok, res = pcall(function()
		local veh = require(RS.Modules.Shared.Vehicles.VehicleUtil)
		local model = veh.GetPlayerSpawnedVehicle(plr)
		local ct = model and model:FindFirstChild('CarType')
		return ct and ct.Value or 'none'
	end)
	add('spawned vehicle: ' .. tostring(ok and res or ('error: ' .. tostring(res))))
end

local text = table.concat(out, '\n')
local copied = false

if not copied and setclipboard then
	local ok, err = pcall(setclipboard, text)
	copied = ok
	if not ok then print(' setclipboard failed: ' .. tostring(err)) end
end
if not copied and toclipboard then
	local ok, err = pcall(toclipboard, text)
	copied = ok
	if not ok then print(' toclipboard failed: ' .. tostring(err)) end
end
if not copied and clipboard and type(clipboard) == 'table' and clipboard.set then
	local ok, err = pcall(clipboard.set, text)
	copied = ok
	if not ok then print('clipboard.set failed: ' .. tostring(err)) end
end

if copied then
	print('copied result')
elseif writefile then
	writefile('de-vehicles.txt', text)
	print('clipboard unavailable')
else
	print(' no clipboard and no writefile,')
end
