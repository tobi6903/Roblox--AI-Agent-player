-- Sends where you are pointing when you use a weapon, so you do the aiming.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("BossAim")

local function aim()
	local camera = workspace.CurrentCamera
	local character = player.Character
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local result = workspace:Raycast(ray.Origin, ray.Direction * 500, params)
	local point = if result then result.Position else ray.Origin + ray.Direction * 150
	local root = character:FindFirstChild("HumanoidRootPart")
	if root then -- turn to face what you are attacking
		local level = Vector3.new(point.X, root.Position.Y, point.Z)
		if (level - root.Position).Magnitude > 1 then
			root.CFrame = CFrame.lookAt(root.Position, level)
		end
	end
	remote:FireServer(point)
end

local hooked = setmetatable({}, { __mode = "k" })

local function watch(character)
	character.ChildAdded:Connect(function(tool)
		if not tool:IsA("Tool") then
			return
		end
		UserInputService.MouseIcon = "rbxasset://textures/GunCursor.png" -- crosshair
		if not hooked[tool] then
			hooked[tool] = true
			tool.Activated:Connect(aim)
		end
	end)
	character.ChildRemoved:Connect(function(tool)
		if tool:IsA("Tool") then
			UserInputService.MouseIcon = ""
		end
	end)
end

if player.Character then
	watch(player.Character)
end
player.CharacterAdded:Connect(watch)
