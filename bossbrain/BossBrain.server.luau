-- Boss Brain: one Script in ServerScriptService.
-- Co-op: grab glowing power cores to zap the robot boss, and dodge its attacks.
-- A live API call picks each attack, who to aim at and how, based on how you have been dodging.
-- Keys: secrets GROQ_API_KEY and/or GEMINI_API_KEY, plus Allow HTTP Requests.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Lighting = game:GetService("Lighting")

local CENTER = Vector3.new(0, 1, -90) -- top of the arena floor
local RADIUS = 70
local BOSS_AVATAR = "BoB1s_reallyCool" -- the boss is a giant copy of this user's avatar
local HITS_PER_PLAYER = 30 -- cores needed to beat the boss, per player

local random = Random.new()
local phase = "quest" -- "quest" rooms first, then the "boss" fight
local stage = 1 -- the boss comes back for a second phase

Lighting.ClockTime = 0 -- night, so the neon glows
Lighting.Ambient, Lighting.OutdoorAmbient = Color3.fromRGB(110, 100, 150), Color3.fromRGB(110, 100, 150)

local speaker = Instance.new("AudioDeviceOutput")
speaker.Parent = SoundService
local function beep(speed)
	local sound = Instance.new("AudioPlayer")
	sound.Asset, sound.PlaybackSpeed, sound.Parent = "rbxasset://sounds/electronicpingshort.wav", speed, SoundService
	local wire = Instance.new("Wire")
	wire.SourceInstance, wire.TargetInstance, wire.Parent = sound, speaker, sound
	sound:Play()
	task.delay(3, sound.Destroy, sound)
end

-- AI ------------------------------------------------------------------------

local function secret(name)
	local ok, value = pcall(HttpService.GetSecret, HttpService, name)
	return if ok then value else nil
end

local function post(url, headers, body)
	headers["Content-Type"] = "application/json"
	local response = HttpService:RequestAsync({ Url = url, Method = "POST", Headers = headers, Body = HttpService:JSONEncode(body) })
	if not response.Success then
		error(`HTTP {response.StatusCode} {string.sub(response.Body, 1, 200)}`, 0)
	end
	return HttpService:JSONDecode(response.Body)
end

local ATTACKS = { "stomp", "punch", "meteors", "charge", "laser", "drones", "swords", "nova" }
local AIMS = { "where_they_are", "where_heading", "their_left", "their_right" }
local MOVE = {
	type = "object",
	properties = {
		attack = { type = "string", enum = ATTACKS },
		aim = { type = "string", enum = AIMS },
		target = { type = "integer" },
		taunt = { type = "string" },
	},
	required = { "attack", "aim", "target", "taunt" },
	additionalProperties = false,
}
-- each request plans several attacks, to stay under free rate limits
local SCHEMA = {
	type = "object",
	properties = { moves = { type = "array", items = MOVE } },
	required = { "moves" },
	additionalProperties = false,
}
local SECONDS_BETWEEN_CALLS = 7 -- Groq's free tier allows about 10 requests a minute

local providers = {}
local groqKey, geminiKey = secret("GROQ_API_KEY"), secret("GEMINI_API_KEY")
if groqKey then
	table.insert(providers, { name = "Groq", ask = function(prompt)
		local response = post("https://api.groq.com/openai/v1/chat/completions", { Authorization = groqKey:AddPrefix("Bearer ") }, {
			model = "openai/gpt-oss-20b",
			messages = { { role = "user", content = prompt } },
			reasoning_effort = "low",
			include_reasoning = false,
			max_completion_tokens = 1024,
			response_format = { type = "json_schema", json_schema = { name = "move", strict = true, schema = SCHEMA } },
		})
		return HttpService:JSONDecode(response.choices[1].message.content)
	end })
end
if geminiKey then
	table.insert(providers, { name = "Gemini", ask = function(prompt)
		local url = "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent"
		local response = post(url, { ["x-goog-api-key"] = geminiKey }, {
			contents = { { role = "user", parts = { { text = prompt } } } },
			generationConfig = { responseMimeType = "application/json", responseJsonSchema = SCHEMA, thinkingConfig = { thinkingLevel = "MINIMAL" } },
		})
		return HttpService:JSONDecode(response.candidates[1].content.parts[1].text)
	end })
end
print(if providers[1] then `Boss brain: {providers[1].name}` else "Boss brain: no API keys found, attacks will be random")

-- World ---------------------------------------------------------------------

local arena = Instance.new("Folder")
arena.Name = "BossArena"
arena.Parent = workspace

local function part(size, position, color, material)
	local p = Instance.new("Part")
	p.Size, p.Position, p.Color = size, position, color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.Parent = arena
	return p
end

local function effect(size, position, color) -- see-through, walk through
	local p = part(size, position, color, Enum.Material.Neon)
	p.CanCollide, p.CanQuery, p.Transparency = false, false, 0.5
	return p
end

local function disc(radius, position, color)
	local p = effect(Vector3.new(0.4, radius * 2, radius * 2), position, color)
	p.Shape = Enum.PartType.Cylinder
	p.Orientation = Vector3.new(0, 0, 90)
	return p
end

local floor = part(Vector3.new(1, RADIUS * 2, RADIUS * 2), CENTER - Vector3.new(0, 0.5, 0), Color3.fromRGB(45, 40, 60), Enum.Material.Slate)
floor.Shape = Enum.PartType.Cylinder
floor.Orientation = Vector3.new(0, 0, 90)
-- wall around the arena: a glowing fence, and a tall invisible barrier nobody can jump
for i = 1, 56 do
	local angle = i / 56 * math.pi * 2
	local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
	local function segment(radius, height, size, color, material)
		local at = CENTER + out * radius + Vector3.new(0, height, 0)
		local p = part(size, at, color, material)
		p.CFrame = CFrame.lookAt(at, Vector3.new(CENTER.X, at.Y, CENTER.Z))
		return p
	end
	local glow = if i % 2 == 0 then Color3.fromRGB(190, 60, 255) else Color3.fromRGB(60, 220, 255)
	segment(RADIUS, 5, Vector3.new(9, 10, 2), glow, Enum.Material.ForceField)
	segment(RADIUS, 10.5, Vector3.new(8.2, 1, 1), glow, Enum.Material.Neon)
	local barrier = segment(RADIUS, 30, Vector3.new(9, 60, 2), glow)
	barrier.Transparency, barrier.CanQuery = 1, false
	-- neon rings painted on the floor
	for _, radius in { 22, 44 } do
		local line = segment(radius, 0.05, Vector3.new(radius * math.pi * 2 / 56, 0.1, 0.7), glow, Enum.Material.Neon)
		line.CanCollide = false
	end
end

local boss = Instance.new("Model")
boss.Name = "Boss"
local function limb(size, offset, color, material)
	local p = part(size, CENTER + offset, color, material or Enum.Material.DiamondPlate)
	p.Parent = boss
	return p
end
local metal = Color3.fromRGB(90, 95, 110)
local body = limb(Vector3.new(9, 9, 6), Vector3.new(0, 9, 0), metal)
limb(Vector3.new(6, 5, 5), Vector3.new(0, 16, 0), metal)
limb(Vector3.new(5, 1, 0.5), Vector3.new(0, 16.5, -2.6), Color3.fromRGB(255, 30, 30), Enum.Material.Neon)
for _, x in { -6.5, 6.5 } do
	limb(Vector3.new(3, 10, 3), Vector3.new(x, 9, 0), metal)
end
for _, x in { -2.5, 2.5 } do
	limb(Vector3.new(3, 5, 4), Vector3.new(x, 2.5, 0), metal)
end
local reactor = limb(Vector3.new(3.5, 3.5, 3.5), Vector3.new(0, 9, -3), Color3.fromRGB(60, 230, 255), Enum.Material.Neon)
reactor.Shape = Enum.PartType.Ball
local glow = Instance.new("PointLight")
glow.Color, glow.Range, glow.Brightness, glow.Parent = reactor.Color, 40, 3, reactor
local sparks = Instance.new("ParticleEmitter")
sparks.Color, sparks.Rate, sparks.Speed = ColorSequence.new(Color3.fromRGB(255, 80, 0)), 80, NumberRange.new(8, 18)
sparks.Lifetime, sparks.SpreadAngle, sparks.LightEmission = NumberRange.new(0.6, 1.2), Vector2.new(180, 180), 1
sparks.Enabled, sparks.Parent = false, reactor

boss.PrimaryPart = body
boss.Parent = arena

local lift = 9 -- how far the boss's pivot sits above the floor
local limbs = {} -- arms and legs of the avatar, for posing
local miniTemplate -- a small copy of the boss
do
	local ok, avatar = pcall(function()
		return Players:CreateHumanoidModelFromUserIdAsync(Players:GetUserIdFromNameAsync(BOSS_AVATAR))
	end)
	if ok then
		avatar.Name = "Boss"
		avatar:ScaleTo(3.5)
		local root = avatar.HumanoidRootPart
		avatar.PrimaryPart = root
		avatar.Humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		root.Anchored = true
		avatar:PivotTo(CFrame.new(CENTER + Vector3.new(0, 20, 0)))
		avatar.Parent = arena
		task.wait() -- let hair and limbs snap into place
		for _, item in avatar:GetDescendants() do
			if item:IsA("BasePart") then
				item.Anchored, item.CanCollide = true, false
			elseif item:IsA("BaseScript") then
				item:Destroy()
			end
		end
		local box, size = avatar:GetBoundingBox()
		lift = root.Position.Y - (box.Position.Y - size.Y / 2)
		miniTemplate = avatar:Clone() -- copied before it gets glows and poses
		miniTemplate.Name = "MiniBoss"
		miniTemplate:ScaleTo(0.75)
		for _, side in { "Right", "Left" } do
			for kind, names in { Arm = { "UpperArm", "LowerArm", "Hand" }, Leg = { "UpperLeg", "LowerLeg", "Foot" } } do
				local top = avatar:FindFirstChild(side .. names[1])
				if top then
					local limb = { pivot = root.CFrame:PointToObjectSpace(top.Position) + Vector3.new(0, top.Size.Y * 0.35, 0), parts = {} }
					local lower = avatar:FindFirstChild(side .. names[2])
					if lower then
						limb.elbow = root.CFrame:PointToObjectSpace(lower.Position) + Vector3.new(0, lower.Size.Y * 0.4, 0)
					end
					for _, name in names do
						local piece = avatar:FindFirstChild(side .. name)
						if piece then
							table.insert(limb.parts, { piece, root.CFrame:ToObjectSpace(piece.CFrame) })
						end
					end
					limbs[string.lower(side) .. kind] = limb
				end
			end
		end
		glow.Parent, sparks.Parent = root, root
		glow.Range, glow.Brightness = 18, 0.6 -- faint, so the outfit's colors show
		boss:Destroy()
		boss, body = avatar, root
	else
		warn(`Could not load the boss avatar, using the robot: {avatar}`)
	end
end

local aura = Instance.new("Highlight")
aura.FillColor, aura.FillTransparency, aura.OutlineColor = Color3.new(1, 1, 1), 1, Color3.fromRGB(60, 230, 255)
aura.DepthMode, aura.Parent = Enum.HighlightDepthMode.Occluded, boss

local rage = false -- below half health the boss gets faster and nastier
local function setRage(on)
	rage, sparks.Enabled = on, on
	local color = if on then Color3.fromRGB(255, 50, 20) else Color3.fromRGB(60, 230, 255)
	reactor.Color, glow.Color, aura.OutlineColor = color, color, color
end

local function burst(position, color, size) -- a quick expanding flash
	local ball = effect(Vector3.one, position, color)
	ball.Shape = Enum.PartType.Ball
	TweenService:Create(ball, TweenInfo.new(0.5), { Size = Vector3.one * size, Transparency = 1 }):Play()
	task.delay(0.5, ball.Destroy, ball)
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function inArena(position)
	local offset = flat(position - CENTER)
	if offset.Magnitude > RADIUS - 4 then
		offset = offset.Unit * (RADIUS - 4)
	end
	return Vector3.new(CENTER.X + offset.X, CENTER.Y, CENTER.Z + offset.Z)
end

local function bossGround()
	return Vector3.new(body.Position.X, CENTER.Y, body.Position.Z)
end

local function moveBoss(ground, lookAt)
	local at = ground + Vector3.new(0, lift, 0)
	local look = Vector3.new(lookAt.X, at.Y, lookAt.Z)
	boss:PivotTo(if (look - at).Magnitude > 1 then CFrame.lookAt(at, look) else CFrame.new(at))
end

-- swing limbs from the shoulder or hip; positive angles go forward and up
local function pose(names, angle, bend) -- bend folds the elbow or knee
	for _, name in names do
		local limb = limbs[name]
		if limb then
			local turn = CFrame.new(limb.pivot) * CFrame.Angles(angle, 0, 0) * CFrame.new(-limb.pivot)
			for i, entry in limb.parts do
				local at = turn
				if i > 1 and bend and limb.elbow then
					at = turn * CFrame.new(limb.elbow) * CFrame.Angles(bend, 0, 0) * CFrame.new(-limb.elbow)
				end
				entry[1].CFrame = body.CFrame * at * entry[2]
			end
		end
	end
end

local function animate(names, from, to, duration)
	local started = os.clock()
	while true do
		local progress = math.min(1, (os.clock() - started) / duration)
		pose(names, from + (to - from) * progress)
		if progress >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
end
local ARMS = { "rightArm", "leftArm" }

-- Fighters ------------------------------------------------------------------

local fighters = {} -- player -> { hits taken, last dodge direction }
local bossHealth, bossMax = 1, 1

local function bossUp()
	return phase == "boss" and bossHealth > 0
end

local aimRemote = Instance.new("RemoteEvent") -- clients say where they are pointing
aimRemote.Name, aimRemote.Parent = "BossAim", game:GetService("ReplicatedStorage")

local function alive(player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if fighters[player] and humanoid and root and humanoid.Health > 0 then
		return root, humanoid
	end
	return nil
end

local function living()
	local list = {}
	for player in fighters do
		if alive(player) then
			table.insert(list, player)
		end
	end
	return list
end

local function airborne(root)
	return root.Position.Y - CENTER.Y > 5
end

local DAMAGE_SCALE = 0.5 -- how hard everything hits players; 1 is the original

local function hurt(player, amount)
	local _, humanoid = alive(player)
	if humanoid then
		fighters[player].hit += 1 -- before the damage: dying removes the record
		humanoid:TakeDamage(amount * DAMAGE_SCALE)
	end
end

local message, tip = "", ""
local TIPS = {
	swords = "⚠ SWORD RAIN: get out of the pink circles!",
	nova = "⚠ NOVA: run far out of the giant circle!",
	stomp = "⚠ STOMP: get away from the feet, then JUMP the orange ring!",
	punch = "⚠ PUNCH: step sideways out of the red lane!",
	meteors = "⚠ METEORS: get out of the red circles!",
	charge = "⚠ CHARGE: step out of the red lane!",
	laser = "⚠ LASER: JUMP over the pink beam!",
	drones = "⚠ DRONES: keep running, they explode on touch!",
}
local function show(text)
	message = text or message
	for _, player in Players:GetPlayers() do
		local gui = player:FindFirstChildOfClass("PlayerGui")
		if not gui then
			continue
		end
		local screen = gui:FindFirstChild("BossHud")
		if not screen then
			screen = Instance.new("ScreenGui")
			screen.Name, screen.ResetOnSpawn = "BossHud", false
			local function box(name, position, size, color)
				local label = Instance.new("TextLabel")
				label.Name, label.Position, label.Size = name, position, size
				label.BackgroundColor3, label.BorderSizePixel = color, 0
				label.TextColor3, label.Font, label.TextScaled = Color3.new(1, 1, 1), Enum.Font.FredokaOne, true
				label.Parent = screen
				return label
			end
			box("Back", UDim2.fromScale(0.2, 0.02), UDim2.fromScale(0.6, 0.05), Color3.fromRGB(40, 20, 20))
			box("Bar", UDim2.fromScale(0.2, 0.02), UDim2.fromScale(0.6, 0.05), Color3.fromRGB(220, 40, 60))
			box("Message", UDim2.fromScale(0.15, 0.09), UDim2.fromScale(0.7, 0.08), Color3.fromRGB(20, 16, 30)).BackgroundTransparency = 0.3
			box("Tip", UDim2.fromScale(0.2, 0.18), UDim2.fromScale(0.6, 0.05), Color3.fromRGB(120, 60, 0)).BackgroundTransparency = 0.2
			box("Buffs", UDim2.fromScale(0.3, 0.8), UDim2.fromScale(0.4, 0.06), Color3.fromRGB(20, 16, 30)).Visible = false
			screen.Back.Text = ""
			screen.Parent = gui
		end
		screen.Bar.Size = UDim2.fromScale(0.6 * math.max(0, bossHealth) / bossMax, 0.05)
		screen.Bar.Text = if stage == 2 then "BOSS · PHASE 2" else "BOSS"
		screen.Bar.BackgroundColor3 = if stage == 2 then Color3.fromRGB(170, 40, 230) else Color3.fromRGB(220, 40, 60)
		screen.Back.Visible, screen.Bar.Visible = phase == "boss", phase == "boss"
		screen.Message.Text = message
		screen.Message.Visible = message ~= ""
		screen.Tip.Text = tip
		screen.Tip.Visible = tip ~= ""
	end
end

-- Items: grab them for a short boost ----------------------------------------

local ITEMS = {
	{ name = "⚡ 2x SPEED", color = Color3.fromRGB(255, 230, 40), take = function(record)
		record.speed = os.clock() + 8
	end },
	{ name = "❤ HEALTH POTION", color = Color3.fromRGB(60, 255, 90), take = function(_, humanoid)
		humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + 50)
	end },
	{ name = "🛡 SHIELD", color = Color3.fromRGB(120, 170, 255), take = function(record, humanoid)
		record.shield = os.clock() + 6
		local field = Instance.new("ForceField")
		field.Parent = humanoid.Parent
		task.delay(6, field.Destroy, field)
	end },
	{ name = "💥 2x POWER", color = Color3.fromRGB(210, 80, 255), take = function(record)
		record.power = os.clock() + 10
	end },
	{ name = "💣 MEGA BOMB", color = Color3.fromRGB(255, 130, 30), take = function()
		bossHealth -= 3
		burst(body.Position, Color3.fromRGB(255, 160, 40), 40)
		show()
	end },
}
local items, itemAt = {}, 0

local function clearItems()
	for _, item in items do
		item.part:Destroy()
	end
	table.clear(items)
end

-- how often each item appears; higher means more often
local RARITY = { ["⚡ 2x SPEED"] = 4, ["❤ HEALTH POTION"] = 1, ["🛡 SHIELD"] = 1, ["💥 2x POWER"] = 4, ["💣 MEGA BOMB"] = 3 }

local function pickItem()
	local total = 0
	for _, kind in ITEMS do
		total += RARITY[kind.name]
	end
	local roll = random:NextNumber(0, total)
	for _, kind in ITEMS do
		roll -= RARITY[kind.name]
		if roll <= 0 then
			return kind
		end
	end
	return ITEMS[1]
end

local function spawnItem()
	local kind = pickItem()
	local angle, distance = random:NextNumber(0, math.pi * 2), random:NextNumber(12, RADIUS - 8)
	local at = CENTER + Vector3.new(math.cos(angle) * distance, 2.5, math.sin(angle) * distance)
	local box = effect(Vector3.new(2.6, 2.6, 2.6), at, kind.color)
	box.Transparency = 0.15
	TweenService:Create(box, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Position = at + Vector3.new(0, 1.5, 0), Orientation = Vector3.new(0, 180, 0) }):Play()
	local sign = Instance.new("BillboardGui")
	sign.Size, sign.StudsOffset, sign.AlwaysOnTop, sign.MaxDistance = UDim2.fromOffset(150, 30), Vector3.new(0, 3, 0), true, 120
	local label = Instance.new("TextLabel")
	label.Size, label.BackgroundTransparency, label.Text = UDim2.fromScale(1, 1), 1, kind.name
	label.TextColor3, label.TextStrokeTransparency, label.Font, label.TextScaled = kind.color, 0, Enum.Font.FredokaOne, true
	label.Parent, sign.Parent = sign, box
	table.insert(items, { part = box, kind = kind, expires = os.clock() + 15 })
end

local function updateItems()
	local now = os.clock()
	if phase == "boss" and now > itemAt and #items < 2 + #living() then
		itemAt = now + 4
		spawnItem()
	end
	for i = #items, 1, -1 do
		local item = items[i]
		local taken = now > item.expires
		for player, record in fighters do
			local root, humanoid = alive(player)
			if not taken and root and (root.Position - item.part.Position).Magnitude < 5 then
				taken = true
				item.kind.take(record, humanoid)
				record.toast, record.toastUntil = item.kind.name, now + 1.5
				beep(2.5)
				burst(item.part.Position, item.kind.color, 12)
			end
		end
		if taken then
			item.part:Destroy()
			table.remove(items, i)
		end
	end
	for player, record in fighters do
		local _, humanoid = alive(player)
		if not humanoid then
			continue
		end
		local speed = if (record.speed or 0) > now then 32 else 16
		if humanoid.WalkSpeed ~= speed then
			humanoid.WalkSpeed = speed
		end
		local active = {}
		if (record.toastUntil or 0) > now then
			table.insert(active, `GOT {record.toast}`)
		end
		for _, buff in { { "speed", "⚡" }, { "shield", "🛡" }, { "power", "💥" } } do
			if (record[buff[1]] or 0) > now then
				table.insert(active, `{buff[2]} {math.ceil(record[buff[1]] - now)}s`)
			end
		end
		local gui = player:FindFirstChildOfClass("PlayerGui")
		local label = gui and gui:FindFirstChild("BossHud") and gui.BossHud:FindFirstChild("Buffs")
		if label then
			label.Text = table.concat(active, "   ")
			label.Visible = active[1] ~= nil
		end
	end
end

-- Mini bosses: little copies that chase players ------------------------------

if not miniTemplate then -- the avatar didn't load
	miniTemplate = Instance.new("Model")
	local cube = effect(Vector3.new(2.5, 3, 2.5), CENTER, Color3.fromRGB(255, 60, 60))
	cube.Name, cube.Transparency = "HumanoidRootPart", 0
	cube.Parent, miniTemplate.PrimaryPart = miniTemplate, cube
end
local miniBox, miniSize = miniTemplate:GetBoundingBox()
local miniLift = miniTemplate.PrimaryPart.Position.Y - (miniBox.Position.Y - miniSize.Y / 2)

local MINI_TYPES = {
	{ name = "MINION", scale = 0.75, health = 1, speed = 10, damage = 8, color = Color3.fromRGB(255, 60, 60), weight = 5 },
	{ name = "SPEEDY", scale = 0.55, health = 1, speed = 14, damage = 5, color = Color3.fromRGB(255, 220, 40), weight = 3 },
	{ name = "BRUTE", scale = 1.3, health = 3, speed = 7.5, damage = 16, color = Color3.fromRGB(190, 60, 255), weight = 2 },
}
local minions, minionAt = {}, 0

local function billboard(parent, text, color, size, offset)
	local sign = Instance.new("BillboardGui")
	sign.Size, sign.StudsOffsetWorldSpace = size, offset
	local label = Instance.new("TextLabel")
	label.Size, label.BackgroundTransparency, label.Text = UDim2.fromScale(1, 1), 1, text
	label.TextColor3, label.TextStrokeTransparency, label.Font, label.TextScaled = color, 0, Enum.Font.FredokaOne, true
	label.Parent, sign.Parent = sign, parent
	return sign, label
end

local function popNumber(position, text, color) -- floating damage number
	local anchor = effect(Vector3.one * 0.2, position + Vector3.new(random:NextNumber(-1.5, 1.5), 1, random:NextNumber(-1.5, 1.5)), color)
	anchor.Transparency = 1
	local sign = billboard(anchor, text, color, UDim2.fromOffset(70, 30), Vector3.zero)
	sign.AlwaysOnTop = true
	TweenService:Create(anchor, TweenInfo.new(0.6), { Position = anchor.Position + Vector3.new(0, 4, 0) }):Play()
	task.delay(0.6, anchor.Destroy, anchor)
end

local function shatter(position, color, count) -- burst into glowing cubes
	for _ = 1, count do
		local bit = effect(Vector3.one * random:NextNumber(0.4, 1.1), position, color)
		bit.Transparency = 0
		local fly = random:NextUnitVector() * random:NextNumber(4, 10)
		TweenService:Create(bit, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { Position = position + Vector3.new(fly.X, math.abs(fly.Y), fly.Z), Orientation = fly * 40, Transparency = 1, Size = Vector3.one * 0.1 }):Play()
		task.delay(0.6, bit.Destroy, bit)
	end
end

local function rigOf(model, root) -- arms and legs of a mini, for running and grabbing
	local rig = {}
	for _, side in { "Right", "Left" } do
		for kind, names in { Arm = { "UpperArm", "LowerArm", "Hand" }, Leg = { "UpperLeg", "LowerLeg", "Foot" } } do
			local top = model:FindFirstChild(side .. names[1])
			if top then
				local limb = { pivot = root.CFrame:PointToObjectSpace(top.Position) + Vector3.new(0, top.Size.Y * 0.35, 0), parts = {} }
				for _, name in names do
					local piece = model:FindFirstChild(side .. name)
					if piece then
						table.insert(limb.parts, { piece, root.CFrame:ToObjectSpace(piece.CFrame) })
					end
				end
				rig[string.lower(side) .. kind] = limb
			end
		end
	end
	return rig
end

local function swingLimb(root, limb, angle)
	if limb then
		local turn = CFrame.new(limb.pivot) * CFrame.Angles(angle, 0, 0) * CFrame.new(-limb.pivot)
		for _, entry in limb.parts do
			entry[1].CFrame = root.CFrame * turn * entry[2]
		end
	end
end

local function clearMinions()
	for _, mini in minions do
		mini.model:Destroy()
	end
	table.clear(minions)
end

-- little block robots guard the quest rooms
local robotTemplate = Instance.new("Model")
local STEEL, DARK = Color3.fromRGB(105, 112, 140), Color3.fromRGB(35, 36, 52)
local function robotPart(model, name, size, at, color, material, ball)
	local p = part(size, at, color, material or Enum.Material.Metal)
	p.Name, p.CanCollide, p.Parent = name, false, model
	if ball then
		p.Shape = Enum.PartType.Ball
	end
	return p
end
do -- a hovering battle bot: "Accent" parts take the color of its type
	local function piece(name, size, offset, color, material, ball)
		return robotPart(robotTemplate, name, size, offset, color, material, ball)
	end
	local glow, red = Enum.Material.Neon, Color3.fromRGB(255, 60, 60)
	robotTemplate.PrimaryPart = piece("HumanoidRootPart", Vector3.new(2.8, 2.4, 1.9), Vector3.new(0, 3.5, 0), DARK)
	piece("Plate", Vector3.new(3.1, 0.7, 2.1), Vector3.new(0, 4.6, 0), STEEL)
	piece("Accent", Vector3.one * 1.1, Vector3.new(0, 3.5, -0.8), red, glow, true)
	piece("Waist", Vector3.new(1.6, 0.6, 1.4), Vector3.new(0, 2, 0), STEEL)
	local jet = piece("Accent", Vector3.new(1, 0.5, 1), Vector3.new(0, 1.5, 0), red, glow)
	local flame = Instance.new("ParticleEmitter")
	flame.Rate, flame.Lifetime, flame.Speed = 30, NumberRange.new(0.2, 0.4), NumberRange.new(4, 7)
	flame.EmissionDirection, flame.LightEmission = Enum.NormalId.Bottom, 1
	flame.Size, flame.Parent = NumberSequence.new(0.8, 0), jet
	piece("Head", Vector3.one * 2.4, Vector3.new(0, 6, 0), STEEL, nil, true)
	piece("Accent", Vector3.new(1.8, 0.45, 0.5), Vector3.new(0, 6.15, -1.05), red, glow)
	piece("Antenna", Vector3.new(0.2, 1.3, 0.2), Vector3.new(0, 7.6, 0), DARK)
	piece("Accent", Vector3.one * 0.55, Vector3.new(0, 8.4, 0), red, glow, true)
	for _, x in { -1, 1 } do
		piece("Shoulder", Vector3.one * 1.6, Vector3.new(x * 2, 4.4, 0), DARK, nil, true)
		piece("Accent", Vector3.new(0.5, 0.9, 0.9), Vector3.new(x * 1.3, 6, 0), red, glow)
		piece("Fist", Vector3.one * 1.5, Vector3.new(x * 2.6, 2.5, -0.7), STEEL, nil, true)
		piece("Accent", Vector3.new(1.1, 0.3, 0.3), Vector3.new(x * 2.6, 2.5, -1.45), red, glow)
	end
end

-- color the bot for its type and give the big ones extra hardware
local function decorate(model, root, kind)
	for _, p in model:GetDescendants() do
		if p.Name == "Accent" then
			p.Color = kind.color
		elseif p:IsA("ParticleEmitter") then
			p.Color = ColorSequence.new(kind.color)
		end
	end
	local scale = kind.scale
	local function add(size, offset, turn, color, material)
		local p = robotPart(model, "Extra", size * scale, Vector3.zero, color, material)
		p.CFrame = root.CFrame * CFrame.new(offset * scale) * turn
	end
	if kind.name == "GUARD BOT" then
		for _, x in { -1, 1 } do
			add(Vector3.new(0.45, 2.2, 0.45), Vector3.new(x * 1.1, 4, 0), CFrame.Angles(0, 0, -x * 0.6), kind.color, Enum.Material.Neon)
			add(Vector3.new(0.6, 1.8, 0.6), Vector3.new(x * 2.6, 1.7, 0), CFrame.Angles(0, 0, -x * 0.7), STEEL)
		end
	elseif kind.name == "TURRET" then
		add(Vector3.new(0.9, 0.9, 3), Vector3.new(0, 1.3, -1.8), CFrame.identity, DARK)
		add(Vector3.new(1.1, 1.1, 0.4), Vector3.new(0, 1.3, -3.4), CFrame.identity, kind.color, Enum.Material.Neon)
	end
end

local ROBOT = { name = "ROBOT", scale = 1, health = 1, speed = 11, damage = 9, color = Color3.fromRGB(255, 110, 60) }
local GUARD = { name = "GUARD BOT", scale = 1.7, health = 4, speed = 8, damage = 18, color = Color3.fromRGB(255, 40, 40) }

-- with no arguments: a random mini boss next to the boss
local function spawnMinion(spot, robot)
	local kind = robot
	if not kind then
		local roll = random:NextNumber(0, 10)
		kind = MINI_TYPES[1]
		for _, option in MINI_TYPES do
			roll -= option.weight
			if roll <= 0 then
				kind = option
				break
			end
		end
	end
	local at = spot
	if not at then
		local angle = random:NextNumber(0, math.pi * 2)
		at = inArena(bossGround() + Vector3.new(math.cos(angle) * 15, 0, math.sin(angle) * 15))
	end
	local model, lift
	if robot then
		model, lift = robotTemplate:Clone(), 3.5 * kind.scale
		model:ScaleTo(kind.scale)
	else
		model, lift = miniTemplate:Clone(), miniLift * kind.scale / 0.75
		model:ScaleTo(model:GetScale() * kind.scale / 0.75)
	end
	model.Name = "MiniBoss"
	local root = model.PrimaryPart
	model:PivotTo(CFrame.new(at + Vector3.new(0, lift, 0)))
	model.Parent = arena
	if robot then
		decorate(model, root, kind)
	end
	local rig = rigOf(model, root)
	local outline = Instance.new("Highlight")
	outline.FillColor, outline.FillTransparency, outline.OutlineColor = kind.color, 1, kind.color
	outline.DepthMode, outline.Parent = Enum.HighlightDepthMode.Occluded, model
	local sign, title = billboard(root, kind.name, kind.color, UDim2.fromOffset(80, 30), Vector3.new(0, lift + 1.5, 0))
	title.Size = UDim2.fromScale(1, 0.65)
	local back = Instance.new("Frame")
	back.Position, back.Size = UDim2.fromScale(0.1, 0.72), UDim2.fromScale(0.8, 0.22)
	back.BackgroundColor3, back.BorderSizePixel, back.Parent = Color3.fromRGB(30, 10, 10), 0, sign
	local bar = Instance.new("Frame")
	bar.Size, bar.BackgroundColor3, bar.BorderSizePixel, bar.Parent = UDim2.fromScale(1, 1), kind.color, 0, back

	-- rise out of a spinning portal
	local portal = disc(1, at + Vector3.new(0, 0.2, 0), kind.color)
	TweenService:Create(portal, TweenInfo.new(0.5, Enum.EasingStyle.Back), { Size = Vector3.new(0.4, 12 * kind.scale, 12 * kind.scale) }):Play()
	task.delay(1.1, portal.Destroy, portal)
	shatter(at + Vector3.new(0, 1, 0), kind.color, 8)
	beep(0.45)

	table.insert(minions, { model = model, root = root, rig = rig, bar = bar, kind = kind, lift = lift, at = at, health = kind.health, bite = 0, grabbed = -1, born = os.clock(), sight = if robot then robot.sight or 120 else math.huge })
end

local function damageMinion(mini, amount)
	if not table.find(minions, mini) then
		return
	end
	mini.health -= amount
	local where = mini.at + Vector3.new(0, mini.lift, 0)
	popNumber(where, `-{amount}`, Color3.new(1, 1, 1))
	mini.bar.Size = UDim2.fromScale(math.max(0, mini.health) / mini.kind.health, 1)
	if mini.health <= 0 then
		shatter(where, mini.kind.color, 16)
		burst(where, mini.kind.color, 16 * mini.kind.scale)
		beep(2)
		mini.model:Destroy()
		table.remove(minions, table.find(minions, mini))
	else
		burst(where, Color3.new(1, 1, 1), 5)
		-- tough ones are knocked back and stunned for a moment
		local nearest, distance = nil, math.huge
		for _, player in living() do
			local gap = flat(alive(player).Position - mini.at)
			if gap.Magnitude < distance then
				nearest, distance = gap, gap.Magnitude
			end
		end
		if mini.kind.speed > 0 and nearest and distance > 0.1 then
			local pushed = mini.at - nearest.Unit * 9
			mini.at = if phase == "quest" then Vector3.new(math.clamp(pushed.X, -27, 27), pushed.Y, pushed.Z) else inArena(pushed)
			mini.bite = os.clock() + 1.5
		end
	end
end

local function fireOrb(mini, target)
	local from = mini.at + Vector3.new(0, mini.lift + 1, 0)
	local orb = effect(Vector3.one * 1.8, from, Color3.fromRGB(255, 80, 30))
	orb.Shape, orb.Transparency = Enum.PartType.Ball, 0
	local direction = (target - from).Unit
	beep(1.7)
	task.spawn(function()
		local born = os.clock()
		while os.clock() - born < 1.5 do
			orb.Position += direction * 36 * RunService.Heartbeat:Wait()
			for _, player in living() do
				if (alive(player).Position - orb.Position).Magnitude < 2.8 then
					hurt(player, 11)
					born = 0
					break
				end
			end
		end
		orb:Destroy()
	end)
end

local function updateMinions(step)
	local now = os.clock()
	if phase == "boss" and now > minionAt and #minions < (if rage then 1 else 0) + #living() then
		minionAt = now + (if rage then 11 else 15) -- the boss is the main fight
		spawnMinion()
	end
	for _, mini in minions do
		local nearest, distance = nil, math.huge
		for _, player in living() do
			local root = alive(player)
			local gap = flat(root.Position - mini.at).Magnitude
			if gap < distance then
				nearest, distance = player, gap
			end
		end
		if not nearest or distance > mini.sight then
			continue
		end
		mini.sight = math.huge -- once it has seen you, it keeps coming
		local root = alive(nearest)
		local toward = flat(root.Position - mini.at)
		local rising = math.max(0, 1 - (now - mini.born) / 0.7)
		if rising == 0 then
			if distance > 2.5 * mini.kind.scale + 1 then
				mini.at += toward.Unit * mini.kind.speed * (if rage then 1.2 else 1) * step
			elseif not mini.kind.shoot and now > mini.bite and now > (fighters[nearest].bitten or 0) and root.Position.Y - CENTER.Y < 7 then
				mini.bite, mini.grabbed = now + 1.2, now
				fighters[nearest].bitten = now + 0.6 -- a crowd can't all bite at once
				burst(root.Position, mini.kind.color, 7)
				hurt(nearest, mini.kind.damage)
			end
		end
		if mini.kind.speed > 0 then -- spread out and surround, instead of stacking up
			for _, other in minions do
				if other ~= mini then
					local gap = flat(mini.at - other.at)
					local room = 2.6 * (mini.kind.scale + other.kind.scale)
					if gap.Magnitude < room then
						local away = if gap.Magnitude > 0.1 then gap.Unit else Vector3.new(random:NextNumber(-1, 1), 0, 1).Unit
						mini.at += away * math.min(room - gap.Magnitude, 14 * step)
					end
				end
			end
			if phase == "quest" then -- stay inside the walls
				mini.at = Vector3.new(math.clamp(mini.at.X, -27, 27), mini.at.Y, mini.at.Z)
			end
		end
		if mini.kind.shoot and rising == 0 and distance < 42 and now > mini.bite then
			mini.bite = now + mini.kind.shoot
			fireOrb(mini, root.Position)
		end
		if toward.Magnitude > 0.5 then
			local pace = now * mini.kind.speed * 1.2
			local height = mini.lift * (1 - rising * 2) + math.abs(math.sin(pace)) * 0.5
			local spot = mini.at + Vector3.new(0, height, 0)
			local lunging = now - mini.grabbed < 0.3
			mini.model:PivotTo(CFrame.lookAt(spot, spot + toward) * CFrame.Angles(if lunging then -0.35 else -0.1, 0, 0))
			local swing = math.sin(pace) * 0.9
			swingLimb(mini.root, mini.rig.rightLeg, swing)
			swingLimb(mini.root, mini.rig.leftLeg, -swing)
			swingLimb(mini.root, mini.rig.rightArm, if lunging then 2.2 else 1.3 - swing * 0.3)
			swingLimb(mini.root, mini.rig.leftArm, if lunging then 2.2 else 1.3 + swing * 0.3)
		end
	end
end

-- Weapons: click or tap, and they aim for you --------------------------------

local function damageBoss(player, amount)
	if (fighters[player].power or 0) > os.clock() then
		amount *= 2
	end
	bossHealth -= amount
	if bossHealth < 0.01 then
		bossHealth = 0
	end
	popNumber(body.Position + Vector3.new(0, 4, 0), `-{amount}`, Color3.fromRGB(255, 220, 60))
	show()
end

-- what a shot from "from" along "direction" hits first: a mini, the boss, or nothing
local function firstHit(from, direction, length)
	local best, bestAt = nil, length
	for _, mini in minions do
		local center = mini.at + Vector3.new(0, mini.lift, 0)
		local along = (center - from):Dot(direction)
		if along >= 0 and along < bestAt and (from + direction * along - center).Magnitude < 2.4 + mini.kind.scale then
			best, bestAt = mini, along
		end
	end
	local level = flat(direction)
	if bossUp() and level.Magnitude > 0.05 then
		local along = flat(body.Position - from):Dot(level) / level:Dot(level)
		local point = from + direction * along
		local height = point.Y - CENTER.Y
		if along > 0 and along < bestAt and flat(point - body.Position).Magnitude < (if stage == 2 then 7 else 5) and height > -1 and height < (if stage == 2 then 28 else 21) then
			best, bestAt = "boss", along
		end
	end
	return best, from + direction * bestAt
end

local function kick(player, strength) -- small camera jolt
	local _, humanoid = alive(player)
	if not humanoid then
		return
	end
	task.spawn(function()
		for _ = 1, 8 do
			humanoid.CameraOffset = random:NextUnitVector() * strength
			task.wait()
		end
		humanoid.CameraOffset = Vector3.zero
	end)
end

local function fade(piece, duration, goal)
	goal = goal or {}
	goal.Transparency = 1
	TweenService:Create(piece, TweenInfo.new(duration, Enum.EasingStyle.Quad), goal):Play()
	task.delay(duration, piece.Destroy, piece)
end

local function lightning(from, to, color, width) -- a jagged bolt
	local last = from
	for i = 1, 7 do
		local point = from:Lerp(to, i / 7)
		if i < 7 then
			point += random:NextUnitVector() * 1.8
		end
		local piece = effect(Vector3.new(width, width, (point - last).Magnitude), (last + point) / 2, color)
		piece.CFrame = CFrame.lookAt((last + point) / 2, point)
		piece.Transparency = 0.05
		fade(piece, 0.25)
		last = point
	end
end

local function ripple(position, color, radius) -- an expanding ring on the floor
	local ring = disc(1, Vector3.new(position.X, CENTER.Y + 0.4, position.Z), color)
	ring.Transparency = 0.3
	fade(ring, 0.4, { Size = Vector3.new(0.4, radius * 2, radius * 2) })
end

local function spotOf(enemy)
	return if enemy == "boss" then body.Position else enemy.at + Vector3.new(0, enemy.lift, 0)
end

local function hitEnemy(player, enemy, miniDamage, bossDamage)
	if enemy ~= "boss" then
		damageMinion(enemy, miniDamage)
	elseif fighters[player] and bossHealth > 0 then
		damageBoss(player, bossDamage)
	end
end

local function slashArc(root, spin, flip, color) -- a glowing crescent that sweeps with the sword
	local base = root.CFrame
	local count = if spin then 30 else 16
	for i = 1, count do
		task.delay(i * 0.007, function()
			local angle = if spin then i / count * math.pi * 2 else (i / count - 0.5) * 3 * (if flip then -1 else 1)
			local out = base:VectorToWorldSpace(Vector3.new(math.sin(angle), 0, -math.cos(angle)))
			local tilt = if spin then 0 else math.sin(angle) * (if flip then -1.6 else 1.6)
			for layer, reach in { if spin then 9 else 7, if spin then 7.5 else 5.8 } do
				local at = base.Position + out * reach + Vector3.new(0, tilt, 0)
				local piece = effect(Vector3.new(2.4, 0.3, if layer == 1 then 0.7 else 2), at, if layer == 1 then Color3.new(1, 1, 1) else color)
				piece.CFrame = CFrame.lookAt(at, at + out)
				piece.Transparency = if layer == 1 then 0 else 0.25
				fade(piece, 0.3, { Position = at + out * 3 })
			end
		end)
	end
end

local function swordWave(player, root, aim, color, hit) -- a crescent of energy that flies forward
	local direction = flat(aim - root.Position)
	direction = if direction.Magnitude > 1 then direction.Unit else flat(root.CFrame.LookVector).Unit
	local right = direction:Cross(Vector3.yAxis)
	local start = root.Position
	local pieces = {}
	for i = -4, 4 do
		local piece = effect(Vector3.new(1.3, 0.5, 1.8 - math.abs(i) * 0.25), start, if i == 0 then Color3.new(1, 1, 1) else color)
		piece.Transparency = 0.1
		pieces[i] = piece
	end
	task.spawn(function()
		local travelled, trail = 4, 8
		while travelled < 24 and fighters[player] and bossHealth > 0 do
			travelled += 70 * RunService.Heartbeat:Wait()
			local middle = start + direction * travelled
			for i, piece in pieces do
				local at = middle + right * i * 1.1 - direction * math.abs(i) * math.abs(i) * 0.22
				piece.CFrame = CFrame.lookAt(at, at + direction)
			end
			if travelled > trail then
				trail += 6
				burst(middle - direction * 2, color, 4)
			end
			for _, mini in table.clone(minions) do
				if not hit[mini] and flat(mini.at - middle).Magnitude < 5 then
					hit[mini] = true
					damageMinion(mini, 0.5)
				end
			end
			if bossUp() and not hit.boss and flat(body.Position - middle).Magnitude < 8 then
				hit.boss = true
				hitEnemy(player, "boss", 0, 0.1)
			end
		end
		for _, piece in pieces do
			fade(piece, 0.2)
		end
	end)
end

local function swingSword(player, tool, root, record, point)
	record.swings = (record.swings or 0) + 1
	local step = record.swings % 4 -- three slashes, then a lightning spin
	local swing = Instance.new("StringValue")
	swing.Name, swing.Value, swing.Parent = "toolanim", "Slash", tool
	local trail = tool.Handle:FindFirstChildOfClass("Trail")
	trail.Enabled = true
	task.delay(0.4, function()
		trail.Enabled = false
	end)

	local direction = flat(point - root.Position)
	direction = if direction.Magnitude > 1 then direction.Unit else flat(root.CFrame.LookVector).Unit
	local facing = CFrame.lookAt(root.Position, root.Position + direction)
	local frame = { CFrame = facing, Position = root.Position }

	if step == 0 then
		local color = Color3.fromRGB(255, 70, 210)
		beep(0.9)
		slashArc(frame, true, false, color)
		ripple(root.Position, color, 16)
		ripple(root.Position, Color3.new(1, 1, 1), 10)
		kick(player, 0.8)
		local targets = {}
		for _, mini in minions do
			if flat(mini.at - root.Position).Magnitude < 10 then
				table.insert(targets, mini)
			end
		end
		if bossUp() and flat(body.Position - root.Position).Magnitude < 14 then
			table.insert(targets, "boss")
		end
		for _, enemy in targets do
			local at = spotOf(enemy)
			lightning(at + Vector3.new(0, 35, 0), at, Color3.fromRGB(190, 220, 255), 0.8)
			burst(at, color, 12)
			hitEnemy(player, enemy, 2, 0.8)
		end
		if targets[1] then
			beep(0.35)
		end
		return
	end

	local color = if step == 1 then Color3.fromRGB(80, 210, 255) else Color3.fromRGB(170, 110, 255)
	beep(if step == 1 then 1.3 else 1.6)
	slashArc(frame, false, step == 2, color)
	-- the blade only hits what is in front of where you aimed
	local hit = {}
	local function cleave(enemy, at, reach)
		local offset = flat(at - root.Position)
		if offset.Magnitude < reach and (offset.Magnitude < 2 or offset.Unit:Dot(direction) > 0.5) then
			hit[enemy] = true
			local spot = spotOf(enemy)
			burst(root.Position:Lerp(spot, if enemy == "boss" then 0.5 else 1), Color3.new(1, 1, 1), 9)
			shatter(spot, color, 8)
			kick(player, 0.35)
			hitEnemy(player, enemy, 1.5, 0.5)
		end
	end
	for _, mini in table.clone(minions) do
		cleave(mini, mini.at, 7)
	end
	if bossUp() then
		cleave("boss", body.Position, 13)
	end
	swordWave(player, root, root.Position + direction * 20, color, hit)
end

local function shootBlaster(player, tool, root, record, point)
	record.shots = (record.shots or 0) + 1
	local charged = record.shots % 6 == 0 -- every sixth shot is a plasma bomb
	local muzzle = tool:FindFirstChild("Muzzle")
	local from = if muzzle then muzzle.Position else root.Position
	local direction = point - from
	direction = if direction.Magnitude > 0.5 then direction.Unit else root.CFrame.LookVector
	local enemy, target = firstHit(from, direction, math.min((point - from).Magnitude + 12, 150))
	local color = if charged then Color3.fromRGB(255, 70, 210) else Color3.fromRGB(80, 255, 160)
	local flight = if charged then 0.35 else 0.13
	local aim = CFrame.lookAt(from, target)

	-- muzzle flash: a star of sparks
	burst(from, Color3.new(1, 1, 1), if charged then 6 else 2.5)
	for i = 1, 4 do
		local spark = effect(Vector3.new(0.2, 0.2, 2.5), from, color)
		spark.CFrame = aim * CFrame.Angles(0, 0, i * math.pi / 2) * CFrame.Angles(0.8, 0, 0) * CFrame.new(0, 0, -1.2)
		spark.Transparency = 0.1
		fade(spark, 0.12)
	end
	beep(if charged then 0.6 else 3)

	local bolt = effect(if charged then Vector3.one * 3.6 else Vector3.new(0.7, 0.7, 4), from, color)
	local core = effect(if charged then Vector3.one * 2 else Vector3.new(0.25, 0.25, 4.6), from, Color3.new(1, 1, 1))
	bolt.Transparency, core.Transparency = 0.2, 0
	if charged then
		bolt.Shape, core.Shape = Enum.PartType.Ball, Enum.PartType.Ball
		kick(player, 0.3)
	end
	for _, piece in { bolt, core } do
		piece.CFrame = aim
		TweenService:Create(piece, TweenInfo.new(flight, Enum.EasingStyle.Linear), { Position = target }):Play()
	end
	for i = 1, if charged then 14 else 5 do -- a spiral of light behind the shot
		local share = i / (if charged then 15 else 6)
		task.delay(flight * share, function()
			local turn = share * math.pi * 6
			local around = aim.RightVector * math.cos(turn) + aim.UpVector * math.sin(turn)
			local bead = effect(Vector3.one * (if charged then 1.1 else 0.45), from:Lerp(target, share) + around * (if charged then 2.6 else 0.8), color)
			bead.Shape, bead.Transparency = Enum.PartType.Ball, 0.1
			fade(bead, 0.25, { Size = Vector3.one * 0.1 })
		end)
	end

	task.delay(flight, function()
		bolt:Destroy()
		core:Destroy()
		if not fighters[player] then
			return
		end
		if enemy then
			burst(target, Color3.new(1, 1, 1), if charged then 14 else 4)
			shatter(target, color, if charged then 20 else 5)
			hitEnemy(player, enemy, if charged then 3 else 1, if charged then 0.6 else 0.2)
		end
		ripple(target, color, if charged then 15 else 4)
		if charged then
			burst(target, color, 26)
			ripple(target, Color3.new(1, 1, 1), 9)
			beep(0.3)
			kick(player, 0.9)
		end
		-- chain lightning jumps on from a hit (the plasma bomb splashes even on a miss)
		if enemy or charged then
			local jumps = 0
			for _, mini in table.clone(minions) do
				if mini ~= enemy and jumps < (if charged then 6 else 1) and flat(mini.at - target).Magnitude < (if charged then 15 else 10) then
					jumps += 1
					lightning(target, spotOf(mini), color, if charged then 0.6 else 0.3)
					damageMinion(mini, if charged then 3 else 0.5)
				end
			end
		end
	end)
end

local function attackWith(player, tool, kind, point)
	local root = alive(player)
	if not root or (phase == "boss" and bossHealth <= 0) then
		return
	end
	if kind == "Sword" then
		swingSword(player, tool, root, fighters[player], point)
	else
		shootBlaster(player, tool, root, fighters[player], point)
	end
end

local WEAPONS = {
	Blaster = {
		cooldown = 0.35,
		handle = { Vector3.new(0.45, 1, 0.55), Color3.fromRGB(35, 35, 45), Enum.Material.Metal },
		parts = { -- size, offset from the grip, color, material, name
			{ Vector3.new(0.75, 0.75, 2.3), CFrame.new(0, 0.65, -0.6), Color3.fromRGB(55, 55, 70), Enum.Material.Metal },
			{ Vector3.new(0.4, 0.4, 1.3), CFrame.new(0, 0.7, -2.3), Color3.fromRGB(120, 125, 140), Enum.Material.Metal },
			{ Vector3.new(0.85, 0.16, 1.7), CFrame.new(0, 0.65, -0.6), Color3.fromRGB(80, 255, 160), Enum.Material.Neon },
			{ Vector3.new(0.18, 0.35, 0.7), CFrame.new(0, 1.2, -0.3), Color3.fromRGB(80, 255, 160), Enum.Material.Neon },
			{ Vector3.new(0.62, 0.62, 0.3), CFrame.new(0, 0.7, -3.05), Color3.fromRGB(80, 255, 160), Enum.Material.Neon, "Muzzle" },
		},
	},
	Sword = {
		cooldown = 0.85,
		handle = { Vector3.new(0.35, 1.2, 0.35), Color3.fromRGB(70, 30, 110), Enum.Material.Fabric },
		parts = {
			{ Vector3.new(0.5, 0.3, 2), CFrame.new(0, 0.75, 0), Color3.fromRGB(255, 200, 60), Enum.Material.Metal },
			{ Vector3.new(0.5, 0.5, 0.5), CFrame.new(0, -0.75, 0), Color3.fromRGB(255, 200, 60), Enum.Material.Metal },
			{ Vector3.new(0.18, 3.6, 0.8), CFrame.new(0, 2.7, 0), Color3.fromRGB(0, 130, 220), Enum.Material.Neon },
			{ Vector3.new(0.18, 0.55, 0.55), CFrame.new(0, 4.5, 0) * CFrame.Angles(math.pi / 4, 0, 0), Color3.fromRGB(0, 130, 220), Enum.Material.Neon },
			{ Vector3.new(0.24, 3.4, 0.2), CFrame.new(0, 2.7, 0), Color3.fromRGB(40, 40, 70), Enum.Material.Metal },
		},
	},
}

local function weaponPart(size, color, material, name)
	local p = Instance.new("Part")
	p.Name, p.Size, p.Color, p.Material = name, size, color, material
	p.CanCollide, p.CanQuery, p.CanTouch, p.Massless = false, false, false, true
	return p
end

local function giveWeapons(player)
	local character = player.Character
	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end
	for name, weapon in WEAPONS do
		for _, holder in { backpack, character } do
			local old = holder:FindFirstChild(name)
			if old then
				old:Destroy()
			end
		end
		local tool = Instance.new("Tool")
		tool.Name, tool.CanBeDropped = name, false
		local handle = weaponPart(weapon.handle[1], weapon.handle[2], weapon.handle[3], "Handle")
		handle.Parent = tool
		for _, spec in weapon.parts do
			local piece = weaponPart(spec[1], spec[3], spec[4], spec[5] or "Piece")
			piece.CFrame = handle.CFrame * spec[2]
			local weld = Instance.new("Weld")
			weld.Part0, weld.Part1, weld.C0 = handle, piece, spec[2]
			weld.Parent = piece
			piece.Parent = tool
		end
		local light = Instance.new("PointLight")
		light.Color, light.Range, light.Brightness, light.Parent = weapon.parts[3][3], 6, 0.6, handle
		if name == "Sword" then
			local low, high = Instance.new("Attachment"), Instance.new("Attachment")
			low.Position, high.Position = Vector3.new(0, 1, 0), Vector3.new(0, 4.7, 0)
			tool.Grip = CFrame.Angles(math.rad(35), 0, 0) -- tip leans forward, out of your face
			low.Parent, high.Parent = handle, handle
			local trail = Instance.new("Trail")
			trail.Attachment0, trail.Attachment1, trail.Lifetime = low, high, 0.25
			trail.Color, trail.LightEmission, trail.Transparency = ColorSequence.new(Color3.fromRGB(150, 240, 255), Color3.fromRGB(190, 60, 255)), 1, NumberSequence.new(0.2, 1)
			trail.Enabled, trail.Parent = false, handle
		end
		tool.Parent = backpack
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	humanoid:EquipTool(backpack.Blaster)
end

aimRemote.OnServerEvent:Connect(function(player, point)
	local record = fighters[player]
	if not record or typeof(point) ~= "Vector3" or not (point.Magnitude < 5000) then
		return
	end
	local tool = player.Character and player.Character:FindFirstChildOfClass("Tool")
	local weapon = tool and WEAPONS[tool.Name]
	if weapon and os.clock() >= (record.ready or 0) then
		record.ready = os.clock() + weapon.cooldown
		attackWith(player, tool, tool.Name, point)
	end
end)

-- Power cores: the players' weapon ------------------------------------------

local function spawnCore()
	local angle, distance = random:NextNumber(0, math.pi * 2), random:NextNumber(18, RADIUS - 8)
	local core = effect(Vector3.new(3, 3, 3), CENTER + Vector3.new(math.cos(angle) * distance, 3, math.sin(angle) * distance), Color3.fromRGB(60, 230, 255))
	core.Name, core.Shape, core.Transparency = "Core", Enum.PartType.Ball, 0.1
	local light = Instance.new("PointLight")
	light.Color, light.Range, light.Parent = core.Color, 16, core
	return core
end

local cores = {}

local function collectCores()
	for i = #cores, 1, -1 do
		for player in fighters do
			local root = alive(player)
			if root and (root.Position - cores[i].Position).Magnitude < 5 then
				local from = cores[i].Position
				local to = body.Position
				local beam = effect(Vector3.new(1.5, 1.5, (to - from).Magnitude), (from + to) / 2, cores[i].Color)
				beam.CFrame = CFrame.lookAt((from + to) / 2, to)
				task.delay(0.25, beam.Destroy, beam)
				cores[i]:Destroy()
				table.remove(cores, i)
				bossHealth -= if (fighters[player].power or 0) > os.clock() then 2 else 1
				beep(1.5 + random:NextNumber(0, 0.3))
				burst(from, Color3.fromRGB(60, 230, 255), 10)
				burst(to, Color3.new(1, 1, 1), 16)
				aura.FillTransparency = 0.2
				task.delay(0.15, function()
					aura.FillTransparency = 1
				end)
				show()
				break
			end
		end
	end
end

-- Attacks: each warns first, so it can always be dodged ----------------------

local function ringWave(windup)
	local origin = bossGround()
	beep(0.6)
	local warning = disc(10, origin + Vector3.new(0, 0.3, 0), Color3.fromRGB(255, 180, 0))
	task.wait(windup)
	warning:Destroy()
	local pieces = {} -- a low glowing wall, so you can see exactly when to jump
	for i = 1, 48 do
		pieces[i] = effect(Vector3.new(1, 2, 1), origin, Color3.fromRGB(255, 130, 0))
		pieces[i].Transparency = 0.2
	end
	local hit, radius = {}, 4
	while radius < RADIUS * 1.6 do
		radius += 38 * RunService.Heartbeat:Wait()
		for i, piece in pieces do
			local angle = i / 48 * math.pi * 2
			local out = Vector3.new(math.cos(angle), 0, math.sin(angle))
			local at = origin + out * radius + Vector3.new(0, 1, 0)
			piece.Size = Vector3.new(radius * math.pi * 2 / 48 + 0.3, 2, 1)
			piece.CFrame = CFrame.lookAt(at, at + out)
			if flat(at - CENTER).Magnitude > RADIUS then
				piece.Transparency = 1
			end
		end
		for _, player in living() do
			local root = alive(player)
			if root and not hit[player] and math.abs(flat(root.Position - origin).Magnitude - radius) < 2.5 and not airborne(root) then
				hit[player] = true
				hurt(player, 30)
			end
		end
	end
	for _, piece in pieces do
		piece:Destroy()
	end
end

local function shake(strength) -- rattle every fighter's camera
	for _, player in living() do
		local _, humanoid = alive(player)
		task.spawn(function()
			local started = os.clock()
			while os.clock() - started < 0.35 do
				humanoid.CameraOffset = random:NextUnitVector() * strength
				RunService.Heartbeat:Wait()
			end
			humanoid.CameraOffset = Vector3.zero
		end)
	end
end

local function stomp()
	for i = 1, if rage then 2 else 1 do
		local leg = { if i == 1 then "rightLeg" else "leftLeg" }
		local origin = bossGround()
		local warning = disc(18, origin + Vector3.new(0, 0.3, 0), Color3.fromRGB(255, 40, 40))
		beep(0.5)
		animate(leg, 0, 1.5, if rage then 0.7 else 0.9) -- foot goes up...
		animate(leg, 1.5, 0, 0.12) -- ...and slams down
		warning:Destroy()
		beep(0.25)
		burst(origin, Color3.fromRGB(255, 170, 60), 36)
		shake(1.2)
		for _, player in living() do
			local root = alive(player)
			if root and flat(root.Position - origin).Magnitude < 18 and not airborne(root) then
				hurt(player, 35)
			end
		end
		task.spawn(ringWave, 0.35)
		task.wait(0.6)
	end
	task.wait(0.8)
end

-- where to aim, given the AI's choice
local function aimAt(root, aim, lead)
	local velocity = flat(root.AssemblyLinearVelocity)
	local forward = flat(root.Position - bossGround())
	local right = if forward.Magnitude > 1 then forward.Unit:Cross(Vector3.yAxis) else Vector3.xAxis
	local offset = if aim == "where_heading" then velocity * lead
		elseif aim == "their_left" then -right * 10
		elseif aim == "their_right" then right * 10
		else Vector3.zero
	return inArena(root.Position + offset)
end

local function meteors(target, aim)
	for _ = 1, if rage then 4 else 3 do
		beep(0.8)
		local spots = {}
		for _, player in living() do
			local root = alive(player)
			table.insert(spots, if player == target then aimAt(root, aim, 1) else inArena(root.Position))
		end
		for _, spot in spots do
			local mark = disc(7, spot + Vector3.new(0, 0.3, 0), Color3.fromRGB(255, 40, 40))
			local rock = effect(Vector3.new(5, 5, 5), spot + Vector3.new(0, 55, 0), Color3.fromRGB(255, 120, 30))
			rock.Shape, rock.Transparency = Enum.PartType.Ball, 0
			TweenService:Create(rock, TweenInfo.new(1, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = spot + Vector3.new(0, 2, 0) }):Play()
			task.delay(1, function()
				mark:Destroy()
				rock:Destroy()
				burst(spot, Color3.fromRGB(255, 150, 40), 16)
				local blast = Instance.new("Explosion")
				blast.Position, blast.BlastPressure, blast.DestroyJointRadiusPercent = spot, 0, 0
				blast.Parent = arena
				for _, player in living() do
					local root = alive(player)
					if root and flat(root.Position - spot).Magnitude < 7 then
						hurt(player, 22)
					end
				end
			end)
		end
		task.wait(0.55)
	end
	task.wait(0.8)
end

local function charge(target, aim)
	local root = alive(target)
	if not root then
		return
	end
	local from, to = bossGround(), aimAt(root, aim, 0.9)
	local path = to - from
	if path.Magnitude < 5 then
		return
	end
	moveBoss(from, to)
	beep(0.4)
	local lane = effect(Vector3.new(14, 0.3, path.Magnitude), from, Color3.fromRGB(255, 40, 40))
	lane.CFrame = CFrame.lookAt((from + to) / 2 + Vector3.new(0, 0.3, 0), to + Vector3.new(0, 0.3, 0))
	task.wait(1)
	lane:Destroy()
	local hit, travelled = {}, 0
	while travelled < path.Magnitude do
		travelled = math.min(path.Magnitude, travelled + (if rage then 110 else 80) * RunService.Heartbeat:Wait())
		moveBoss(from + path.Unit * travelled, to + path.Unit * 5)
		for _, player in living() do
			local other = alive(player)
			if other and not hit[player] and flat(other.Position - bossGround()).Magnitude < 8 then
				hit[player] = true
				hurt(player, 35)
			end
		end
	end
end

local function laser(target, aim)
	local root = alive(target)
	if not root then
		return
	end
	local origin = bossGround()
	local toward = flat(root.Position - origin)
	local start = math.atan2(toward.Z, toward.X)
	local direction = if aim == "their_left" then 1 elseif aim == "their_right" then -1 else (if random:NextInteger(0, 1) == 0 then 1 else -1)
	local length = RADIUS * 2
	local beams = {} -- two opposite beams when the boss is furious
	for i = 1, if rage then 2 else 1 do
		beams[i] = effect(Vector3.new(1.5, 1.5, length), origin, Color3.fromRGB(255, 0, 90))
	end
	local hit = {}
	local function place(angle)
		local headings = {}
		for i, beam in beams do
			local turn = angle + (i - 1) * math.pi
			local heading = Vector3.new(math.cos(turn), 0, math.sin(turn))
			beam.CFrame = CFrame.lookAt(origin + heading * length / 2 + Vector3.new(0, 2, 0), origin + heading * length + Vector3.new(0, 2, 0))
			headings[i] = heading
		end
		return headings
	end
	beep(2.2)
	local angle = start - direction * 1.2
	place(angle)
	task.wait(0.8)
	local turned = 0
	while turned < math.pi * 1.6 do
		local step = (if rage then 2.1 else 1.7) * RunService.Heartbeat:Wait()
		turned += step
		angle += direction * step
		for _, heading in place(angle) do
			for _, player in living() do
				local other = alive(player)
				if other and not hit[player] and not airborne(other) then
					local offset = flat(other.Position - origin)
					if offset:Dot(heading) > 0 and (offset - heading * offset:Dot(heading)).Magnitude < 2 then
						hit[player] = true
						hurt(player, 30)
					end
				end
			end
		end
	end
	for _, beam in beams do
		beam:Destroy()
	end
end

-- little red drones hunt players while the boss gets on with its next attack
local function drones(target)
	local speed = if rage then 15 else 12.5 -- players run at 16
	for i = 1, if rage then 5 else 3 do
		local list = living()
		if #list == 0 then
			return
		end
		local prey = if i % 2 == 1 and alive(target) then target else list[random:NextInteger(1, #list)]
		local drone = effect(Vector3.new(3, 3, 3), body.Position, Color3.fromRGB(255, 30, 60))
		drone.Shape, drone.Transparency = Enum.PartType.Ball, 0
		local light = Instance.new("PointLight")
		light.Color, light.Range, light.Parent = drone.Color, 14, drone
		beep(1.8)
		task.spawn(function()
			local born = os.clock()
			while os.clock() - born < 6 and bossHealth > 0 do
				local step = RunService.Heartbeat:Wait()
				local root = alive(prey)
				if not root then
					break
				end
				local path = root.Position - drone.Position
				if path.Magnitude < 3.5 then
					hurt(prey, 18)
					break
				end
				drone.Position += path.Unit * speed * step
			end
			burst(drone.Position, drone.Color, 9)
			drone:Destroy()
		end)
		task.wait(0.35)
	end
	task.wait(0.5)
end

-- a punch pose is { shoulder angle, elbow bend, body twist, lunge in studs }
local function strike(arm, side, base, from, to, duration, snap)
	local started = os.clock()
	while true do
		local progress = math.min(1, (os.clock() - started) / duration)
		local eased = if snap then progress * progress else 1 - (1 - progress) ^ 2
		local function mix(i)
			return from[i] + (to[i] - from[i]) * eased
		end
		boss:PivotTo(base * CFrame.new(0, 0, -mix(4)) * CFrame.Angles(0, mix(3) * side, 0))
		pose(arm, mix(1), mix(2))
		if progress >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
end

-- a combo of punches ending in a two-fisted mega punch, each throwing a giant energy fist
local function punch(target, aim)
	local count = if rage then 5 else 3
	for i = 1, count do
		local root = alive(target)
		if not root then
			break
		end
		local mega = i == count
		local from, spot = bossGround(), aimAt(root, aim, 0.7)
		local path = flat(spot - from)
		local direction = if path.Magnitude > 1 then path.Unit else Vector3.zAxis
		local length = RADIUS * 1.5
		moveBoss(from, from + direction * 10)
		local base = boss:GetPivot()
		local middle = from + direction * length / 2 + Vector3.new(0, 0.3, 0)
		local lane = effect(Vector3.new(if mega then 13 else 8, 0.3, length), middle, Color3.fromRGB(255, 40, 40))
		lane.CFrame = CFrame.lookAt(middle, middle + direction)

		local side = if mega then 0 elseif i % 2 == 1 then 1 else -1
		local arm = if mega then ARMS else { if side == 1 then "rightArm" else "leftArm" }
		if not mega then
			pose({ if side == 1 then "leftArm" else "rightArm" }, 0.5, 1.7) -- other hand guards
		end
		local rest = { 0, 0, 0, 0 }
		local wound = if mega then { -1.3, 2.3, 0, -4 } else { -0.9, 2.1, -0.6, -2 }
		local struck = if mega then { 1.6, 0, 0, 9 } else { 1.57, 0, 0.45, 6 }
		strike(arm, side, base, rest, wound, if mega then 0.75 elseif rage then 0.4 else 0.55, false)
		lane:Destroy()
		beep(if mega then 0.3 else 0.7)
		strike(arm, side, base, wound, struck, 0.11, true)

		local hand = boss:FindFirstChild(if side == -1 then "LeftHand" else "RightHand")
		local height = if hand then hand.Position.Y - CENTER.Y else 10
		burst(if hand then hand.Position else from + Vector3.new(0, height, 0), Color3.new(1, 1, 1), if mega then 22 else 12)
		if mega then
			shake(1.5)
		end
		task.spawn(function()
			local fist = effect(Vector3.one * (if mega then 12 else 7), from, Color3.fromRGB(255, 120, 30))
			fist.Transparency = 0.15
			local fire = Instance.new("Fire")
			fire.Size, fire.Heat, fire.Parent = if mega then 18 else 10, 0, fist
			local hit, travelled, trail = {}, 6, 6
			while travelled < length do
				travelled += 95 * RunService.Heartbeat:Wait()
				local y = 3.5 + (height - 3.5) * math.max(0, 1 - (travelled - 6) / 18) -- dives from the hand
				local at = from + direction * travelled + Vector3.new(0, y, 0)
				fist.CFrame = CFrame.lookAt(at, at + direction)
				if travelled > trail then
					trail += 9
					burst(at - direction * 4, Color3.fromRGB(255, 200, 60), if mega then 9 else 5)
				end
				for _, player in living() do
					local other = alive(player)
					if other and not hit[player] then
						local offset = flat(other.Position - from)
						local along = offset:Dot(direction)
						if math.abs(along - travelled) < 5 and (offset - direction * along).Magnitude < (if mega then 7 else 4.5) then
							hit[player] = true
							hurt(player, if mega then 40 else 25)
						end
					end
				end
			end
			burst(fist.Position, Color3.fromRGB(255, 120, 30), if mega then 30 else 18)
			fist:Destroy()
		end)
		task.wait(if mega then 0.35 else 0.12) -- hold the follow-through
		strike(arm, side, base, struck, rest, 0.15, false)
		pose(ARMS, 0)
	end
	task.wait(0.4)
end

-- the other attacks get a pose while they play
local function posed(attack, angle)
	return function(target, aim)
		animate(ARMS, 0, angle, 0.25)
		attack(target, aim)
		animate(ARMS, angle, 0, 0.25)
	end
end

local function swords(target, aim) -- phase 2: giant blades from the sky
	for _ = 1, 4 do
		local spots = {}
		for _, player in living() do
			local root = alive(player)
			table.insert(spots, if player == target then aimAt(root, aim, 0.8) else inArena(root.Position))
		end
		for _ = 1, 9 do
			local angle, distance = random:NextNumber(0, math.pi * 2), random:NextNumber(4, RADIUS - 8)
			table.insert(spots, CENTER + Vector3.new(math.cos(angle) * distance, 0, math.sin(angle) * distance))
		end
		beep(1.4)
		for _, spot in spots do
			local mark = disc(5, spot + Vector3.new(0, 0.3, 0), Color3.fromRGB(255, 60, 220))
			local blade = effect(Vector3.new(0.8, 16, 3), spot + Vector3.new(0, 60, 0), Color3.fromRGB(220, 90, 255))
			local guard = effect(Vector3.new(1.4, 1, 6), spot + Vector3.new(0, 68, 0), Color3.fromRGB(255, 200, 60))
			blade.Transparency, guard.Transparency = 0, 0
			local fall = TweenInfo.new(1, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			TweenService:Create(blade, fall, { Position = spot + Vector3.new(0, 7, 0) }):Play()
			TweenService:Create(guard, fall, { Position = spot + Vector3.new(0, 15, 0) }):Play()
			task.delay(1, function()
				mark:Destroy()
				burst(spot, Color3.fromRGB(220, 90, 255), 13)
				for _, player in living() do
					local root = alive(player)
					if flat(root.Position - spot).Magnitude < 5 then
						hurt(player, 30)
					end
				end
				task.wait(0.35)
				fade(blade, 0.3)
				fade(guard, 0.3)
			end)
		end
		task.wait(0.75)
	end
	task.wait(0.8)
end

local function nova(target, aim) -- phase 2: one enormous blast
	local root = alive(target)
	if not root then
		return
	end
	local spot = aimAt(root, aim, 0.6)
	local mark = disc(24, spot + Vector3.new(0, 0.35, 0), Color3.fromRGB(255, 40, 120))
	local orb = effect(Vector3.one, spot + Vector3.new(0, 30, 0), Color3.fromRGB(255, 80, 200))
	orb.Shape, orb.Transparency = Enum.PartType.Ball, 0.1
	TweenService:Create(orb, TweenInfo.new(1.9), { Size = Vector3.one * 16, Position = spot + Vector3.new(0, 8, 0) }):Play()
	for i = 1, 6 do
		beep(0.6 + i * 0.25)
		lightning(spot + Vector3.new(random:NextNumber(-20, 20), 0, random:NextNumber(-20, 20)), orb.Position, Color3.fromRGB(255, 120, 230), 0.5)
		task.wait(0.32)
	end
	mark:Destroy()
	orb:Destroy()
	burst(spot, Color3.new(1, 1, 1), 50)
	ripple(spot, Color3.fromRGB(255, 80, 200), 30)
	beep(0.2)
	shake(2)
	for _, player in living() do
		local other = alive(player)
		if flat(other.Position - spot).Magnitude < 24 then
			hurt(player, 55)
		end
	end
	task.wait(0.6)
end

local run = { swords = posed(swords, 3), nova = posed(nova, 2.6), stomp = stomp, punch = punch, meteors = posed(meteors, 2.9), charge = posed(charge, -1), laser = posed(laser, 1.6), drones = posed(drones, 2) }

-- The brain -----------------------------------------------------------------

local history = {} -- what was tried and how well it worked
local queue, thinking, lastCall = {}, false, -math.huge

local function think(list)
	if thinking or not providers[1] or #queue > 1 or os.clock() - lastCall < SECONDS_BETWEEN_CALLS then
		return
	end
	thinking, lastCall = true, os.clock()
	local view = {}
	for index, player in list do
		local root, humanoid = alive(player)
		local offset, velocity = root.Position - bossGround(), root.AssemblyLinearVelocity
		table.insert(view, {
			player = index, health = math.round(humanoid.Health),
			distance = math.round(flat(offset).Magnitude), speed = math.round(flat(velocity).Magnitude),
			circling = if flat(velocity):Dot(flat(offset):Cross(Vector3.yAxis)) > 3 then "right" elseif flat(velocity):Dot(flat(offset):Cross(Vector3.yAxis)) < -3 then "left" else "neither",
			jumping = airborne(root), timesHit = fighters[player].hit,
		})
	end
	local prompt = `You are the brain of a giant robot boss in a friendly Roblox co-op game. Plan your next 3 attacks in "moves", as a clever combo.\n`
		.. `stomp: hurts anyone near your feet, then sends a ring players must jump. punch: a fast combo of giant fists down straight lanes. meteors: blasts that land on players. `
		.. `charge: you dash at one player. laser: a beam sweeping around you, players jump over it. `
		.. `drones: hunters that chase players while your next attack lands, a good setup for a combo. `
		.. `swords (phase 2 only): giant blades rain down. nova (phase 2 only): a huge blast around one player. `
		.. `You are in phase {stage}.\n`
		.. `aim: where_they_are hits players who stop, where_heading hits players who run straight, `
		.. `their_left and their_right catch sidesteppers (for the laser they set which way it sweeps).\n`
		.. `Learn from the history: repeat what hits, change what misses, and do not be predictable. `
		.. `Never use the same aim three times in a row.\n`
		.. `Players: {HttpService:JSONEncode(view)}\nRecent attacks: {HttpService:JSONEncode(history)}\n`
		.. `"target" is a player number. "taunt" is a short, funny, kind taunt under 60 characters; write NAME where the target's name goes.`

	task.spawn(function()
		for _, provider in providers do
			local started = os.clock()
			local ok, reply = pcall(provider.ask, prompt)
			local plan, names = {}, {}
			if ok and type(reply) == "table" and type(reply.moves) == "table" then
				for _, move in reply.moves do
					if #plan < 3 and run[move.attack] then
						move.player = list[move.target] or list[1]
						table.insert(plan, move)
						table.insert(names, `{move.attack} ({move.aim})`)
					end
				end
			end
			if plan[1] then
				print(`{provider.name} planned {table.concat(names, ", ")} in {math.round((os.clock() - started) * 1000)} ms`)
				queue = plan
				break
			end
			warn(`{provider.name} failed: {if ok then "unusable reply" else reply}`)
		end
		thinking = false
	end)
end

local function taunt(move)
	local viewer = Players:GetPlayers()[1]
	local ok, clean = pcall(function()
		return TextService:FilterStringAsync(string.sub(move.taunt, 1, 80), viewer.UserId):GetNonChatStringForBroadcastAsync()
	end)
	if not ok then
		return ""
	end
	local name = string.gsub(move.player.DisplayName, "%%", "%%%%")
	return (string.gsub(clean, "NAME", name))
end

-- Fights --------------------------------------------------------------------

Players.PlayerRemoving:Connect(function(player)
	fighters[player] = nil
end)

local coreAt = 0
RunService.Heartbeat:Connect(function(step)
	if not next(fighters) then
		return
	end
	for player in if phase == "boss" then fighters else {} do -- nobody leaves the arena mid-fight
		local root = alive(player)
		if root then
			local offset = flat(root.Position - CENTER)
			if offset.Magnitude > RADIUS - 1.5 then
				local character = player.Character
				character:PivotTo(character:GetPivot() + offset.Unit * (RADIUS - 4) - offset)
			end
		end
	end
	collectCores()
	updateItems()
	if phase ~= "boss" or bossHealth > 0 then
		updateMinions(step)
	end
	if phase == "boss" and #cores < 1 + #living() and os.clock() > coreAt then
		coreAt = os.clock() + 1.5
		table.insert(cores, spawnCore())
	end
end)

local GROWTH = 1.3
local wings, rocks, extras = {}, {}, {}

local function resizeBoss(factor)
	pose({ "rightArm", "leftArm", "rightLeg", "leftLeg" }, 0)
	boss:ScaleTo(boss:GetScale() * factor)
	lift *= factor
	for _, limb in limbs do
		limb.pivot *= factor
		if limb.elbow then
			limb.elbow *= factor
		end
		for _, entry in limb.parts do
			entry[2] = entry[2].Rotation + entry[2].Position * factor
		end
	end
	local ground = bossGround()
	moveBoss(ground, ground + Vector3.new(0, 0, 10))
end

local function resetBoss()
	if stage == 1 then
		return
	end
	for _, list in { extras, rocks } do
		for _, item in list do
			item:Destroy()
		end
		table.clear(list)
	end
	table.clear(wings)
	resizeBoss(1 / GROWTH)
	stage = 1
	Lighting.Ambient, Lighting.OutdoorAmbient = Color3.fromRGB(110, 100, 150), Color3.fromRGB(110, 100, 150)
end

local function armBoss() -- wings, horns, burning fists and orbiting rocks
	local hot, violet = Color3.fromRGB(255, 50, 60), Color3.fromRGB(190, 40, 255)
	local function glowing(size, color, parent)
		local p = effect(size, body.Position, color)
		p.Transparency, p.Parent = 0.1, parent
		return p
	end
	for _, side in { -1, 1 } do
		for i = 1, 6 do
			local feather = glowing(Vector3.new(1.1, 17 - i * 1.8, 0.4), violet:Lerp(hot, i / 6), boss)
			local wing = { part = feather, side = side, hinge = Vector3.new(side * 2, 3, 4), offset = CFrame.new(side * i * 2.4, 5 - i * 0.7, 0) * CFrame.Angles(0, 0, -side * (0.25 + i * 0.2)) }
			feather.CFrame = body.CFrame * CFrame.new(wing.hinge) * wing.offset
			table.insert(wings, wing)
			table.insert(extras, feather)
		end
	end
	local head = boss:FindFirstChild("Head")
	if head then
		for _, side in { -1, 1 } do
			local horn = glowing(Vector3.new(0.9, 5, 0.9), hot, boss)
			horn.CFrame = head.CFrame * CFrame.new(side * head.Size.X * 0.45, head.Size.Y * 0.75, 0) * CFrame.Angles(0, 0, -side * 0.6)
			table.insert(extras, horn)
		end
	end
	for _, name in { "RightHand", "LeftHand" } do
		local hand = boss:FindFirstChild(name)
		if hand then
			local fire = Instance.new("Fire")
			fire.Size, fire.Color, fire.SecondaryColor, fire.Parent = 12, hot, violet, hand
			table.insert(extras, fire)
		end
	end
	for _ = 1, 10 do
		local rock = glowing(Vector3.one * random:NextNumber(1.2, 2.8), hot, arena)
		rock.Material, rock.Transparency = Enum.Material.CrackedLava, 0
		table.insert(rocks, rock)
	end
end

RunService.Heartbeat:Connect(function() -- flap the wings and spin the rocks
	if stage ~= 2 then
		return
	end
	local now = os.clock()
	for _, wing in wings do
		wing.part.CFrame = body.CFrame * CFrame.new(wing.hinge) * CFrame.Angles(0, wing.side * math.sin(now * 3) * 0.4, 0) * wing.offset
	end
	for i, rock in rocks do
		local angle = now * 0.9 + i / #rocks * math.pi * 2
		rock.CFrame = CFrame.new(body.Position + Vector3.new(math.cos(angle) * 14, math.sin(now * 2 + i) * 4, math.sin(angle) * 14)) * CFrame.Angles(now + i, now, 0)
	end
end)

local function transform() -- the boss falls, then rises stronger
	stage, bossHealth = 2, 0
	table.clear(queue)
	clearMinions()
	tip = ""
	show("💥 THE BOSS FALLS...")
	local base = boss:GetPivot()
	animate(ARMS, 0, -0.7, 0.4)
	local started = os.clock()
	while os.clock() - started < 1.5 do
		local sink = math.min(1, (os.clock() - started) / 0.8)
		boss:PivotTo(base + random:NextUnitVector() * 0.5 + Vector3.new(0, -5 * sink, 0))
		RunService.Heartbeat:Wait()
	end
	show("💀 IT IS NOT OVER... PHASE 2!")
	Lighting.Ambient, Lighting.OutdoorAmbient = Color3.fromRGB(170, 40, 60), Color3.fromRGB(170, 40, 60)
	for i = 1, 16 do
		local angle = i / 16 * math.pi * 2
		local strike = bossGround() + Vector3.new(math.cos(angle) * 16, 0, math.sin(angle) * 16)
		lightning(strike + Vector3.new(0, 60, 0), strike, Color3.fromRGB(255, 120, 200), 1.2)
		burst(strike, Color3.fromRGB(255, 50, 90), 10)
		beep(0.3 + i * 0.05)
		task.wait(0.11)
	end
	boss:PivotTo(base)
	resizeBoss(GROWTH)
	armBoss()
	setRage(true)
	burst(body.Position, Color3.new(1, 1, 1), 80)
	ripple(bossGround(), Color3.fromRGB(255, 50, 90), 65)
	ripple(bossGround(), Color3.fromRGB(190, 40, 255), 45)
	shake(2.5)
	beep(0.2)
	animate(ARMS, 0, 2.7, 0.4)
	task.wait(1)
	animate(ARMS, 2.7, 0, 0.3)
	bossMax = math.max(1, #living()) * HITS_PER_PLAYER
	bossHealth = bossMax
	show()
end

local function bossFight() -- returns true if the players win
	resetBoss()
	phase = "boss"
	table.clear(fighters)
	table.clear(history)
	table.clear(queue)
	for _, core in cores do
		core:Destroy()
	end
	table.clear(cores)
	clearItems()
	clearMinions()
	setRage(false)
	moveBoss(CENTER, CENTER + Vector3.new(0, 0, 10))

	while #Players:GetPlayers() == 0 do
		task.wait(0.5)
	end
	for count = 5, 1, -1 do
		bossHealth, bossMax = 1, 1
		show(`Boss fight in {count}... grab the blue cores, dodge the red!`)
		beep(1)
		task.wait(1)
	end

	for index, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid and humanoid.Health > 0 then
			local field = character:FindFirstChildOfClass("ForceField")
			if field then
				field:Destroy()
			end
			humanoid.Health = humanoid.MaxHealth
			character:PivotTo(CFrame.new(CENTER + Vector3.new((index - 1) * 6 - 6, 4, 35)))
			fighters[player] = { hit = 0, root = character:FindFirstChild("HumanoidRootPart") }
			giveWeapons(player)
			humanoid.Died:Once(function()
				fighters[player] = nil -- out until the next fight
			end)
		end
	end

	bossMax = math.max(1, #living()) * HITS_PER_PLAYER
	bossHealth = bossMax
	minionAt = os.clock() + 12
	show("FIGHT! Aim and click to shoot. Press 2 for the sword.")
	task.wait(1.5)

	while #living() > 0 do
		if bossHealth <= 0 then
			if stage == 2 then
				break
			end
			transform()
		end
		if not rage and bossHealth <= bossMax / 2 then
			setRage(true)
			show("🔥 THE BOSS IS FURIOUS! Double stomps, five-punch combos, twin lasers!")
			beep(0.3)
			burst(body.Position, Color3.fromRGB(255, 50, 20), 45)
			task.wait(1.5)
		end
		local list = living()
		local move = table.remove(queue, 1)
		if not move or not alive(move.player) then
			move = {
				attack = ATTACKS[random:NextInteger(1, if stage == 2 then #ATTACKS else 6)],
				aim = AIMS[random:NextInteger(1, #AIMS)],
				player = list[random:NextInteger(1, #list)],
			}
		end
		if stage == 1 and (move.attack == "swords" or move.attack == "nova") then
			move.attack = ATTACKS[random:NextInteger(1, 6)]
		end
		tip = TIPS[move.attack]
		show(if move.taunt then `🤖 {taunt(move)}` else "")

		local before = fighters[move.player].hit
		moveBoss(bossGround(), alive(move.player).Position)
		run[move.attack](move.player, move.aim)

		local record = fighters[move.player]
		table.insert(history, { attack = move.attack, aim = move.aim, hitTarget = not record or record.hit > before })
		if #history > 6 then
			table.remove(history, 1)
		end
		list = living()
		if #list > 0 and bossHealth > 0 then
			think(list) -- the call runs while the boss walks
			local goal = inArena(CENTER + Vector3.new(random:NextNumber(-20, 20), 0, random:NextNumber(-20, 20)))
			local from, started = bossGround(), os.clock()
			local pause = if rage then 0.45 else 0.8
			-- wait a little longer if the AI is still deciding
			while os.clock() - started < pause or (thinking and not queue[1] and os.clock() - started < 2) do
				local progress = math.min(1, (os.clock() - started) / pause)
				moveBoss(from:Lerp(goal, progress), goal)
				local swing = if progress < 1 then math.sin((os.clock() - started) * 10) * 0.55 else 0
				pose({ "rightLeg", "leftArm" }, swing)
				pose({ "leftLeg", "rightArm" }, -swing)
				RunService.Heartbeat:Wait()
			end
			pose({ "rightLeg", "leftLeg", "rightArm", "leftArm" }, 0)
		end
		tip = ""
		show()
	end

	clearMinions()
	tip = ""
	local won = stage == 2 and bossHealth <= 0
	show(if won then "🏆 BOSS DESTROYED! Humans win!" else "🤖 The boss wins. Try again!")
	if won then
		task.spawn(function() -- fireworks
			for _ = 1, 20 do
				local at = CENTER + Vector3.new(random:NextNumber(-35, 35), random:NextNumber(20, 45), random:NextNumber(-35, 35))
				burst(at, Color3.fromHSV(random:NextNumber(), 0.8, 1), 18)
				beep(random:NextNumber(0.8, 2))
				task.wait(0.25)
			end
		end)
	end
	task.wait(8)
	resetBoss()
	return won
end

-- The quest: two locked rooms, then the boss ---------------------------------

local FLOOR_Y = CENTER.Y
local function wall(x, z, width, depth)
	local stone = Color3.fromRGB(60, 55, 85)
	part(Vector3.new(width, 14, depth), Vector3.new(x, FLOOR_Y + 7, z), stone, Enum.Material.Brick)
	local trim = part(Vector3.new(width + 0.2, 0.6, depth + 0.2), Vector3.new(x, FLOOR_Y + 14.3, z), Color3.fromRGB(190, 60, 255), Enum.Material.Neon)
	trim.CanCollide = false
	local barrier = part(Vector3.new(width, 40, depth), Vector3.new(x, FLOOR_Y + 34, z), stone)
	barrier.Transparency, barrier.CanQuery = 1, false
end
local ROOM_COLORS = { Color3.fromRGB(50, 55, 70), Color3.fromRGB(70, 45, 55), Color3.fromRGB(45, 30, 30), Color3.fromRGB(35, 55, 65), Color3.fromRGB(55, 40, 75) }
for i, color in ROOM_COLORS do
	local start = -14 + (i - 1) * 80
	part(Vector3.new(60, 1, 80), Vector3.new(0, FLOOR_Y - 0.5, start + 40), color, Enum.Material.Metal)
	for _, x in { -28, 28 } do
		local strip = effect(Vector3.new(0.6, 0.1, 78), Vector3.new(x, FLOOR_Y + 0.1, start + 40), Color3.fromHSV((i * 0.17) % 1, 0.8, 1))
		strip.Transparency = 0
	end
end
for z = -2, 383, 27 do -- ceiling lamps
	for _, x in { -18, 18 } do
		local lamp = effect(Vector3.new(3, 0.5, 3), Vector3.new(x, FLOOR_Y + 17, z), Color3.fromRGB(255, 225, 180))
		lamp.Transparency = 0.2
		local light = Instance.new("PointLight")
		light.Color, light.Range, light.Brightness, light.Parent = lamp.Color, 34, 1.4, lamp
	end
end
wall(-31, 186, 2, 402)
wall(31, 186, 2, 402)
wall(0, -15, 60, 2)
for _, z in { 66, 146, 226, 306, 386 } do
	wall(-18.5, z, 23, 2)
	wall(18.5, z, 23, 2)
end

local function makeDoor(z)
	local closed = Vector3.new(0, FLOOR_Y + 7, z)
	local door = part(Vector3.new(14, 14, 2), closed, Color3.fromRGB(255, 190, 40), Enum.Material.DiamondPlate)
	local sign, label = billboard(door, "", Color3.fromRGB(255, 230, 120), UDim2.fromOffset(220, 40), Vector3.new(0, 10, 0))
	sign.MaxDistance = 90 -- only the nearest door's label shows
	return {
		z = z,
		lock = function(text)
			door.Position, door.CanCollide, door.CanQuery = closed, true, true
			label.Text = text
		end,
		open = function()
			label.Text = ""
			door.CanCollide, door.CanQuery = false, false
			TweenService:Create(door, TweenInfo.new(1.2, Enum.EasingStyle.Quad), { Position = closed - Vector3.new(0, 14.5, 0) }):Play()
			burst(closed, Color3.fromRGB(255, 220, 80), 30)
			shatter(closed, Color3.fromRGB(255, 220, 80), 30)
			beep(0.3)
		end,
	}
end
local doors = { makeDoor(66), makeDoor(146), makeDoor(226), makeDoor(306), makeDoor(386) }

local keys = {}
local function makeKey(x, z)
	local at = Vector3.new(x, FLOOR_Y + 3, z)
	local gold = Color3.fromRGB(255, 215, 50)
	local key = effect(Vector3.new(0.6, 3, 0.6), at, gold)
	key.Transparency = 0
	local ring = effect(Vector3.new(0.6, 1.8, 1.8), at + Vector3.new(0, 2.2, 0), gold)
	ring.Shape, ring.Transparency = Enum.PartType.Cylinder, 0
	local tooth = effect(Vector3.new(0.6, 0.5, 1.2), at + Vector3.new(0, -1.2, 0.8), gold)
	tooth.Transparency = 0
	billboard(key, "🔑 KEY", gold, UDim2.fromOffset(90, 30), Vector3.new(0, 4.5, 0))
	local light = Instance.new("PointLight")
	light.Color, light.Range, light.Parent = gold, 18, key
	table.insert(keys, { at = at, parts = { key, ring, tooth } })
end

local function removeKey(index)
	for _, p in keys[index].parts do
		p:Destroy()
	end
	table.remove(keys, index)
end

local function grabKeys()
	local got = 0
	for i = #keys, 1, -1 do
		for _, player in living() do
			local root = alive(player)
			if flat(root.Position - keys[i].at).Magnitude < 4.5 then
				burst(keys[i].at, Color3.fromRGB(255, 215, 50), 14)
				beep(2.2)
				removeKey(i)
				got += 1
				break
			end
		end
	end
	return got
end

local function anyoneAt(z)
	for _, player in living() do
		local offset = alive(player).Position - Vector3.new(0, 0, z)
		if math.abs(offset.X) < 9 and math.abs(offset.Z) < 9 then
			return true
		end
	end
	return false
end

local function join(player, spot)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or humanoid.Health <= 0 or not player:FindFirstChildOfClass("Backpack") then
		return
	end
	local field = character:FindFirstChildOfClass("ForceField")
	if field then
		field:Destroy()
	end
	humanoid.Health = humanoid.MaxHealth
	character:PivotTo(CFrame.lookAt(spot, spot + Vector3.zAxis))
	fighters[player] = { hit = 0, root = root }
	giveWeapons(player)
	humanoid.Died:Once(function()
		fighters[player] = nil -- respawns at the room's checkpoint
	end)
end

-- keeps the room running until "done" says so
local function play(checkpoint, done)
	while true do
		for index, player in Players:GetPlayers() do
			if not fighters[player] then
				join(player, checkpoint + Vector3.new((index - 1) % 4 * 5 - 7, 0, 0))
			end
		end
		local finished, text = done()
		if finished then
			return
		end
		show(text)
		task.wait(0.1)
	end
end

local function robotsLeft()
	return #minions
end

local SCOUT = { name = "SCOUT", scale = 0.7, health = 1, speed = 15, damage = 6, color = Color3.fromRGB(255, 220, 40) }
local TURRET = { name = "TURRET", scale = 1.2, health = 2, speed = 0, damage = 0, color = Color3.fromRGB(255, 120, 30), shoot = 1.7, sight = 45 }

local function spawnGroup(kind, start, spots)
	for _, spot in spots do
		spawnMinion(Vector3.new(spot[1], FLOOR_Y, start + spot[2]), kind)
	end
end

local function hitAgain(timers, player, seconds) -- true if the hazard may hurt again
	if os.clock() < (timers[player] or 0) then
		return false
	end
	timers[player] = os.clock() + seconds
	return true
end

-- kill every wave, grab the dropped key, open the door
local function waveRoom(door, start, title, waves)
	local wave, hasKey, dropped = 0, false, false
	play(Vector3.new(0, FLOOR_Y + 3, start + 7), function()
		if not dropped then
			if #minions > 0 then
				return false, `{title} - wave {wave}/{#waves}: {#minions} robots left!`
			end
			if wave < #waves then
				wave += 1
				waves[wave]()
				beep(0.4)
				return false, `{title} - wave {wave}/{#waves} incoming!`
			end
			dropped = true
			makeKey(0, start + 45)
		end
		if not hasKey then
			hasKey = grabKeys() > 0
			return false, "The robots dropped a key! Grab it."
		end
		return anyoneAt(door.z), "You have the key! Take it to the golden door."
	end)
	door.open()
end

local function scrapyard(door)
	local s = -14
	waveRoom(door, s, "ROOM 1/5 SCRAPYARD", {
		function()
			spawnGroup(ROBOT, s, { { -18, 36 }, { 14, 40 }, { -4, 48 }, { 20, 56 }, { -22, 60 }, { 6, 66 }, { -12, 70 }, { 12, 72 } })
		end,
		function()
			spawnGroup(SCOUT, s, { { -24, 50 }, { 24, 50 }, { -16, 68 }, { 16, 68 }, { 0, 72 } })
			spawnGroup(GUARD, s, { { 0, 62 } })
		end,
	})
end

local function laserHall(door)
	local s = 66
	spawnGroup(ROBOT, s, { { -18, 28 }, { 18, 32 }, { 0, 44 }, { -20, 52 }, { 20, 56 }, { -10, 68 }, { 10, 70 } })
	spawnGroup(GUARD, s, { { -6, 70 }, { 12, 50 } })
	makeKey(-24, s + 26)
	makeKey(25, s + 48)
	makeKey(-22, s + 72)

	local lasers, zapped, found = {}, {}, 0
	for i = 1, 3 do
		lasers[i] = effect(Vector3.new(60, 0.8, 0.8), Vector3.new(0, FLOOR_Y + 2, s + 40), Color3.fromRGB(255, 0, 90))
		lasers[i].Transparency = 0.15
	end
	local on = RunService.Heartbeat:Connect(function()
		for i, laser in lasers do
			local z = s + 44 + math.sin(os.clock() * (0.7 + i * 0.25) + i * 2.1) * 30
			laser.Position = Vector3.new(0, FLOOR_Y + 2, z)
			for _, player in living() do
				local root = alive(player)
				if math.abs(root.Position.Z - z) < 1.5 and not airborne(root) and hitAgain(zapped, player, 1) then
					hurt(player, 18)
				end
			end
		end
	end)
	play(Vector3.new(0, FLOOR_Y + 3, s + 7), function()
		found += grabKeys()
		if found < 3 then
			return false, `ROOM 2/5 LASER HALL: find 3 keys ({found}/3). Jump over the lasers!`
		end
		return anyoneAt(door.z), "All 3 keys! Take them to the golden door."
	end)
	door.open()
	on:Disconnect()
	for _, laser in lasers do
		laser:Destroy()
	end
end

local function lavaPit(door)
	local s = 146
	local lava = effect(Vector3.new(60, 0.4, 60), Vector3.new(0, FLOOR_Y + 0.2, s + 40), Color3.fromRGB(190, 60, 10))
	lava.Transparency, lava.Material = 0, Enum.Material.CrackedLava
	local made = { lava }
	for i, z in { 16, 28, 40, 52, 64 } do
		local x = if i % 2 == 1 then -6 else 6
		local rock = part(Vector3.new(9, 1.5, 8), Vector3.new(x, FLOOR_Y + 0.75, s + z), Color3.fromRGB(80, 80, 100), Enum.Material.Basalt)
		local rim = effect(Vector3.new(9.4, 0.2, 8.4), Vector3.new(x, FLOOR_Y + 1.45, s + z), Color3.fromRGB(80, 230, 255))
		rim.Transparency = 0.5
		table.insert(made, rock)
		table.insert(made, rim)
	end
	spawnGroup(TURRET, s, { { -23, 26 }, { 23, 40 }, { -23, 56 }, { 23, 68 } })
	makeKey(0, s + 76)

	local burned, found = {}, 0
	local on = RunService.Heartbeat:Connect(function()
		for _, player in living() do
			local root, humanoid = alive(player)
			local hip = if humanoid.RigType == Enum.HumanoidRigType.R6 then 2 else humanoid.HipHeight
			local feet = root.Position.Y - hip - root.Size.Y / 2
			local z = root.Position.Z - s
			if z > 10 and z < 70 and feet < FLOOR_Y + 0.8 and hitAgain(burned, player, 0.5) then
				hurt(player, 14)
				burst(root.Position - Vector3.new(0, 2, 0), Color3.fromRGB(255, 130, 0), 7)
			end
		end
	end)
	play(Vector3.new(0, FLOOR_Y + 3, s + 5), function()
		found += grabKeys()
		if found < 1 then
			return false, "ROOM 3/5 LAVA PIT: jump across the rocks, dodge the turrets, grab the key!"
		end
		return anyoneAt(door.z), "Got it! Open the golden door."
	end)
	door.open()
	on:Disconnect()
	clearMinions()
	for _, p in made do
		p:Destroy()
	end
end

local function crushers(door)
	local s = 226
	local rows = {}
	for i, z in { 18, 30, 42, 54, 66 } do
		local block = effect(Vector3.new(58, 6, 7), Vector3.new(0, FLOOR_Y + 12, s + z), Color3.fromRGB(90, 90, 110))
		block.Transparency, block.Material = 0, Enum.Material.DiamondPlate
		local mark = effect(Vector3.new(58, 0.2, 7), Vector3.new(0, FLOOR_Y + 0.2, s + z), Color3.fromRGB(255, 30, 30))
		rows[i] = { block = block, mark = mark, z = s + z, delay = i * 0.65 }
	end
	spawnGroup(SCOUT, s, { { -20, 24 }, { 20, 36 }, { -20, 48 }, { 20, 60 }, { 0, 74 } })
	makeKey(-20, s + 36)
	makeKey(20, s + 76)

	local squashed, found = {}, 0
	local on = RunService.Heartbeat:Connect(function()
		for _, row in rows do
			local t = (os.clock() + row.delay) % 2.8
			-- up, slam, hold, rise
			local height = if t < 1.6 then 12 elseif t < 1.75 then 12 - (t - 1.6) / 0.15 * 9 elseif t < 2.3 then 3 else 3 + (t - 2.3) / 0.5 * 9
			row.block.Position = Vector3.new(0, FLOOR_Y + height, row.z)
			row.mark.Transparency = if t > 0.9 and t < 2.3 then 0.3 else 0.9
			if height < 6 then
				for _, player in living() do
					local root = alive(player)
					if math.abs(root.Position.Z - row.z) < 4.2 and hitAgain(squashed, player, 1.5) then
						hurt(player, 40)
						if alive(player) then
							player.Character:PivotTo(player.Character:GetPivot() + Vector3.new(0, 0, row.z - 6 - root.Position.Z))
						end
					end
				end
			end
		end
	end)
	play(Vector3.new(0, FLOOR_Y + 3, s + 7), function()
		found += grabKeys()
		if found < 2 then
			return false, `ROOM 4/5 CRUSHERS: time your run! Keys {found}/2`
		end
		return anyoneAt(door.z), "Both keys! Get to the golden door."
	end)
	door.open()
	on:Disconnect()
	clearMinions()
	for _, row in rows do
		row.block:Destroy()
		row.mark:Destroy()
	end
end

local function coreChamber(door)
	local s = 306
	local middle = Vector3.new(0, FLOOR_Y + 2, s + 42)
	local beam = effect(Vector3.new(0.8, 0.8, 58), middle, Color3.fromRGB(255, 0, 90))
	beam.Transparency = 0.15
	local zapped = {}
	local on = RunService.Heartbeat:Connect(function()
		local angle = os.clock() * 1.3
		local along = Vector3.new(math.sin(angle), 0, math.cos(angle))
		beam.CFrame = CFrame.lookAt(middle, middle + along)
		for _, player in living() do
			local root = alive(player)
			local offset = flat(root.Position - middle)
			if offset.Magnitude < 29 and (offset - along * offset:Dot(along)).Magnitude < 1.5 and not airborne(root) and hitAgain(zapped, player, 1) then
				hurt(player, 18)
			end
		end
	end)
	waveRoom(door, s, "ROOM 5/5 CORE CHAMBER", {
		function()
			spawnGroup(ROBOT, s, { { -20, 34 }, { 20, 34 }, { -10, 52 }, { 10, 52 }, { -22, 66 }, { 22, 66 } })
		end,
		function()
			spawnGroup(SCOUT, s, { { -24, 40 }, { 24, 40 }, { -14, 70 }, { 14, 70 } })
			spawnGroup(TURRET, s, { { -24, 74 }, { 24, 74 } })
		end,
		function()
			spawnGroup(GUARD, s, { { -12, 66 }, { 12, 66 } })
			spawnGroup(ROBOT, s, { { -22, 30 }, { 22, 30 }, { -22, 56 }, { 22, 56 }, { 0, 74 } })
		end,
	})
	on:Disconnect()
	beam:Destroy()
end

local rooms = { scrapyard, laserHall, lavaPit, crushers, coreChamber }

while true do
	phase = "quest"
	bossHealth = 1
	table.clear(fighters)
	clearMinions()
	clearItems()
	while #keys > 0 do
		removeKey(1)
	end
	for i, door in doors do
		door.lock(if i == #doors then "🔒 BOSS" else `🔒 ROOM {i + 1}`)
	end
	while #Players:GetPlayers() == 0 do
		task.wait(0.5)
	end
	for i, room in rooms do
		clearMinions() -- nothing follows you from the last room
		room(doors[i])
		task.wait(1)
	end
	show("The final door is open... the BOSS awaits!")
	task.wait(2.5)
	while not bossFight() do -- losing retries the boss, not the whole quest
		task.wait(0.5)
	end
end
