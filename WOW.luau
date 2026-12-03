-- ANTICHEAT TEST HARNESS (client half)
-- Simulates common Bedwars-style cheats so you can practice detecting them server-side.
-- Right Shift hides the panel. Click buttons or use the hotkeys shown.

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

-- StaffDetector config: set a group id + minimum rank, or leave 0 to treat the place owner as "staff"
local STAFF_GROUP_ID = 0
local STAFF_MIN_RANK = 200

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("CheatTestRemote", 10)

local on, timers = {}, {}
local DEFAULT_WALK, DEFAULT_JUMP = 16, 50

local function fire(...)
	if remote then remote:FireServer(...) end
end

local function parts()
	local c = player.Character
	if not c then return end
	local hum = c:FindFirstChildOfClass("Humanoid")
	local root = c:FindFirstChild("HumanoidRootPart")
	if hum and root then return c, hum, root end
end

local function every(id, interval, dt)
	timers[id] = (timers[id] or 0) + dt
	if timers[id] >= interval then
		timers[id] = 0
		return true
	end
	return false
end

-- nearest dummy or other player within maxDist; returns the target's root part and distance
local function nearestTarget(maxDist)
	local _, _, root = parts()
	if not root then return end
	local best, bestD
	local function consider(r)
		if not r then return end
		local d = (r.Position - root.Position).Magnitude
		if d <= maxDist and (not bestD or d < bestD) then best, bestD = r, d end
	end
	for _, m in CollectionService:GetTagged("TestDummy") do
		consider(m:FindFirstChild("HumanoidRootPart"))
	end
	for _, p in Players:GetPlayers() do
		if p ~= player and p.Character then consider(p.Character:FindFirstChild("HumanoidRootPart")) end
	end
	return best, bestD
end

---------------------------------------------------------------- GUI
local themes = {
	default = { bg = Color3.fromRGB(25, 25, 30), title = Color3.fromRGB(255, 120, 120), btn = Color3.fromRGB(55, 55, 65), on = Color3.fromRGB(60, 160, 80) },
	lightning = { bg = Color3.fromRGB(12, 10, 35), title = Color3.fromRGB(255, 235, 90), btn = Color3.fromRGB(35, 30, 80), on = Color3.fromRGB(120, 90, 230) },
}
local theme = themes.default

local gui = Instance.new("ScreenGui")
gui.Name = "CheatPanel"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
gui.Parent = player:WaitForChild("PlayerGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(310, 470)
frame.Position = UDim2.fromOffset(10, 10)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 30)
title.BackgroundTransparency = 1
title.Text = "Anticheat Test Panel (RShift hides)"
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.Parent = frame

local list = Instance.new("ScrollingFrame")
list.Size = UDim2.new(1, -8, 1, -36)
list.Position = UDim2.fromOffset(4, 32)
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 5
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.CanvasSize = UDim2.new()
list.Parent = frame
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 4)
layout.Parent = list

local function notify(text)
	local l = Instance.new("TextLabel")
	l.Size = UDim2.fromOffset(360, 34)
	l.Position = UDim2.new(0.5, -180, 0, 12)
	l.BackgroundColor3 = theme.bg
	l.TextColor3 = theme.title
	l.Font = Enum.Font.GothamBold
	l.TextSize = 14
	l.Text = text
	l.Parent = gui
	Instance.new("UICorner", l).CornerRadius = UDim.new(0, 6)
	Debris:AddItem(l, 3)
end

local cheats
local buttons = {}

local function applyTheme()
	frame.BackgroundColor3 = theme.bg
	title.TextColor3 = theme.title
	for _, c in cheats do
		local b = buttons[c.id]
		if b then b.BackgroundColor3 = on[c.id] and theme.on or theme.btn end
	end
end

---------------------------------------------------------------- Cheat state helpers
local lightningToken = 0
local staffConn
local origMaterials = {}
local noclipOrig = {}
local disabledObjects = {}
local textureToken = 0
local jumpOrig

local function checkStaff(p)
	if p == player then return end
	local isStaff
	if STAFF_GROUP_ID > 0 then
		local ok, rank = pcall(function() return p:GetRankInGroup(STAFF_GROUP_ID) end)
		isStaff = ok and rank >= STAFF_MIN_RANK
	else
		isStaff = p.UserId == game.CreatorId
	end
	if isStaff then notify("STAFF DETECTED: " .. p.Name) end
end

local function applyStreamer(hide)
	for _, p in Players:GetPlayers() do
		local h = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
		if h then
			h.DisplayDistanceType = hide and Enum.HumanoidDisplayDistanceType.None or Enum.HumanoidDisplayDistanceType.Viewer
		end
	end
	pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, not hide) end)
	pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, not hide) end)
end

---------------------------------------------------------------- Cheat definitions
-- toggle(state): runs when switched; tick(dt, char, hum, root): runs every frame while on; action(): one-shot
cheats = {
	-- Movement
	{ id = "Speed", label = "Speed (WalkSpeed 80)", reapply = true,
		toggle = function(s)
			local _, hum = parts()
			if hum then hum.WalkSpeed = s and 80 or (on.Sprint and 24 or DEFAULT_WALK) end
		end },
	{ id = "SpeedCF", label = "Speed (CFrame step)",
		tick = function(dt, c, hum, root)
			if hum.MoveDirection.Magnitude > 0 then root.CFrame += hum.MoveDirection * 60 * dt end
		end },
	{ id = "Sprint", label = "Sprint (always sprinting, 24)",
		toggle = function(s)
			local _, hum = parts()
			if hum and not on.Speed then hum.WalkSpeed = s and 24 or DEFAULT_WALK end
		end,
		tick = function(dt, c, hum)
			if not on.Speed then hum.WalkSpeed = 24 end
		end },
	{ id = "HighJump", label = "High Jump (JumpPower 150)", reapply = true,
		toggle = function(s)
			local _, hum = parts()
			if not hum then return end
			if s then
				jumpOrig = { use = hum.UseJumpPower, power = hum.JumpPower, height = hum.JumpHeight }
				hum.UseJumpPower = true
				hum.JumpPower = 150
			elseif jumpOrig then
				hum.UseJumpPower = jumpOrig.use
				hum.JumpPower = jumpOrig.power
				hum.JumpHeight = jumpOrig.height
				jumpOrig = nil
			else
				hum.JumpPower = DEFAULT_JUMP
			end
		end },
	{ id = "InfJump", label = "Infinite Jump" },
	{ id = "LongJump", label = "Long Jump (forward boost)" },
	{ id = "Fly", label = "Fly (velocity)",
		toggle = function(s)
			local _, _, root = parts()
			if not s and root then root.AssemblyLinearVelocity = Vector3.zero end
		end,
		tick = function(dt, c, hum, root)
			local cam = workspace.CurrentCamera.CFrame
			local dir = Vector3.zero
			if UIS:IsKeyDown(Enum.KeyCode.W) then dir += cam.LookVector end
			if UIS:IsKeyDown(Enum.KeyCode.S) then dir -= cam.LookVector end
			if UIS:IsKeyDown(Enum.KeyCode.A) then dir -= cam.RightVector end
			if UIS:IsKeyDown(Enum.KeyCode.D) then dir += cam.RightVector end
			if UIS:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.yAxis end
			if UIS:IsKeyDown(Enum.KeyCode.LeftShift) then dir -= Vector3.yAxis end
			root.AssemblyLinearVelocity = dir * 70 + Vector3.new(0, 1.9, 0)
		end },
	{ id = "Noclip", label = "Noclip",
		toggle = function(s)
			if not s then
				for p, v in noclipOrig do
					if p.Parent then p.CanCollide = v end
				end
				noclipOrig = {}
			end
		end,
		tick = function(dt, c)
			for _, p in c:GetDescendants() do
				if p:IsA("BasePart") then
					if noclipOrig[p] == nil then noclipOrig[p] = p.CanCollide end
					p.CanCollide = false
				end
			end
		end },
	{ id = "Spider", label = "Spider (wall climb)",
		tick = function(dt, c, hum, root)
			local params = RaycastParams.new()
			params.FilterDescendantsInstances = { c }
			if workspace:Raycast(root.Position, root.CFrame.LookVector * 3, params) then
				local v = root.AssemblyLinearVelocity
				root.AssemblyLinearVelocity = Vector3.new(v.X, 40, v.Z)
			end
		end },
	{ id = "Teleport", label = "Teleport forward 60 studs",
		action = function()
			local _, _, root = parts()
			if root then root.CFrame += root.CFrame.LookVector * 60 end
		end },
	{ id = "Velocity", label = "Velocity (anti-knockback)",
		tick = function(dt, c, hum, root)
			local v = root.AssemblyLinearVelocity
			if hum.MoveDirection.Magnitude < 0.1 then
				root.AssemblyLinearVelocity = Vector3.new(0, v.Y, 0)
			end
		end },

	-- Combat
	{ id = "KillAura", label = "KillAura (30 stud reach, auto-hit)",
		tick = function(dt, c, hum, root)
			if not every("KillAura", 0.15, dt) then return end
			local t, d = nearestTarget(30)
			if t then
				root.CFrame = CFrame.lookAt(root.Position, Vector3.new(t.Position.X, root.Position.Y, t.Position.Z))
				fire("hit", t, d)
			end
		end },
	{ id = "ProjectileAura", label = "ProjectileAura (auto-shoot, 120 studs)",
		tick = function(dt, c, hum, root)
			if not every("ProjectileAura", 0.5, dt) then return end
			local t = nearestTarget(120)
			if t then fire("projectile", root.Position, t.Position, t) end
		end },
	{ id = "AimAssist", label = "AimAssist (hold right mouse)" },
	{ id = "Nuker", label = "Nuker (break blocks in 25 studs)",
		tick = function(dt, c, hum, root)
			if not every("Nuker", 0.1, dt) then return end
			local n = 0
			for _, b in CollectionService:GetTagged("TestBlock") do
				local d = (b.Position - root.Position).Magnitude
				if d <= 25 then
					fire("break", b, d)
					n += 1
					if n >= 3 then break end
				end
			end
		end },
	{ id = "Disabler", label = "Disabler (tamper with anticheat scripts)",
		toggle = function(s)
			if not s then
				for d, info in disabledObjects do
					pcall(function()
						if d:IsA("LocalScript") then d.Enabled = info.enabled else d.Parent = info.parent end
					end)
				end
				disabledObjects = {}
			end
		end,
		tick = function(dt)
			if not every("Disabler", 1, dt) then return end
			local hit = 0
			local roots = { player:FindFirstChild("PlayerScripts"), player:FindFirstChild("PlayerGui"), ReplicatedStorage }
			for _, r in roots do
				if r then
					for _, d in r:GetDescendants() do
						local name = d.Name:lower()
						if name:find("anticheat") or name:find("heartbeat") then
							if not disabledObjects[d] then
								disabledObjects[d] = { parent = d.Parent, enabled = d:IsA("LocalScript") and d.Enabled }
								if d:IsA("LocalScript") then d.Enabled = false else d.Parent = nil end
								hit += 1
							end
						end
					end
				end
			end
			if hit > 0 then fire("disablerReport", hit) end
		end },

	-- Utility
	{ id = "AutoConsume", label = "AutoConsume (heal below 60%)",
		tick = function(dt, c, hum)
			if every("AutoConsume", 0.5, dt) and hum.Health < hum.MaxHealth * 0.6 then
				fire("consume", "healing_potion")
			end
		end },
	{ id = "AutoBuy", label = "AutoBuy (constant buy requests)",
		tick = function(dt)
			if every("AutoBuy", 1, dt) then
				local items = { "wool", "stone_sword", "iron_armor" }
				timers.buyIndex = ((timers.buyIndex or 0) % #items) + 1
				fire("buy", items[timers.buyIndex], 1)
			end
		end },
	{ id = "SetPlayerLevel", label = "SetPlayerLevel (fake level 999)",
		action = function()
			player:SetAttribute("Level", 999) -- local only, never replicates
			fire("setLevel", 999)
			notify("Tried to set level to 999 (check server output)")
		end },
	{ id = "GodMode", label = "Fake God Mode (huge health)", reapply = true,
		toggle = function(s)
			local _, hum = parts()
			if hum then
				hum.MaxHealth = s and 1e9 or 100
				hum.Health = hum.MaxHealth
			end
		end },
	{ id = "RemoteSpam", label = "Remote spam (20 calls/frame)",
		tick = function(dt)
			for _ = 1, 20 do fire("spam", os.clock()) end
		end },

	-- Visual / client-side
	{ id = "StaffDetector", label = "StaffDetector (alerts when staff joins)",
		toggle = function(s)
			if staffConn then staffConn:Disconnect() staffConn = nil end
			if s then
				staffConn = Players.PlayerAdded:Connect(checkStaff)
				for _, p in Players:GetPlayers() do task.spawn(checkStaff, p) end
				notify("Staff detector ON")
			end
		end },
	{ id = "StreamerMode", label = "StreamerMode (hide names, chat, list)",
		toggle = function(s) applyStreamer(s) end,
		tick = function(dt)
			if every("Streamer", 1, dt) then applyStreamer(true) end
		end },
	{ id = "TexturePack", label = "TexturePack (swap materials locally)",
		toggle = function(s)
			textureToken += 1
			local token = textureToken
			task.spawn(function()
				if s then
					local n = 0
					for _, d in workspace:GetDescendants() do
						if d:IsA("BasePart") and not d:IsA("Terrain") and not Players:GetPlayerFromCharacter(d.Parent)
							and d.Material ~= Enum.Material.SmoothPlastic then
							origMaterials[d] = d.Material
							d.Material = Enum.Material.SmoothPlastic
							n += 1
							if n % 300 == 0 then
								task.wait()
								if token ~= textureToken then return end
							end
						end
					end
				else
					for part, mat in origMaterials do
						if part.Parent then part.Material = mat end
					end
					origMaterials = {}
				end
			end)
		end },
	{ id = "LightningTheme", label = "Lightning theme (storm + purple UI)",
		toggle = function(s)
			theme = s and themes.lightning or themes.default
			applyTheme()
			lightningToken += 1
			local token = lightningToken
			local cc = Lighting:FindFirstChild("CheatLightningCC")
			if not s then
				if cc then cc:Destroy() end
				return
			end
			if not cc then
				cc = Instance.new("ColorCorrectionEffect")
				cc.Name = "CheatLightningCC"
				cc.Parent = Lighting
			end
			cc.TintColor = Color3.fromRGB(190, 200, 255)
			cc.Brightness = -0.1
			cc.Saturation = -0.2
			task.spawn(function()
				while lightningToken == token do
					task.wait(math.random(30, 80) / 10)
					if lightningToken ~= token then break end
					cc.Brightness = 0.7
					task.wait(0.08)
					cc.Brightness = -0.1
					task.wait(0.1)
					cc.Brightness = 0.8
					TweenService:Create(cc, TweenInfo.new(0.6), { Brightness = -0.1 }):Play()
				end
			end)
		end },

	-- Test helpers (not cheats): give your anticheat something to react to
	{ id = "TestKnockback", label = "[test] Server knockback me",
		action = function() fire("testKnockback") end },
	{ id = "TestDamage", label = "[test] Server damage me (30)",
		action = function() fire("testDamage") end },
}

---------------------------------------------------------------- Buttons
local function activate(c)
	if c.action then
		c.action()
		return
	end
	on[c.id] = not on[c.id]
	if c.toggle then c.toggle(on[c.id]) end
	local b = buttons[c.id]
	if b then b.BackgroundColor3 = on[c.id] and theme.on or theme.btn end
end

for i, c in cheats do
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, -10, 0, 26)
	b.LayoutOrder = i
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.Gotham
	b.TextSize = 12
	b.TextXAlignment = Enum.TextXAlignment.Left
	b.Text = "  " .. c.label
	b.Parent = list
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
	b.Activated:Connect(function() activate(c) end)
	buttons[c.id] = b
end
applyTheme()

---------------------------------------------------------------- Input
UIS.InputBegan:Connect(function(input, typing)
	if typing then return end
	if input.KeyCode == Enum.KeyCode.RightShift then
		frame.Visible = not frame.Visible
		return
	end
end)

UIS.JumpRequest:Connect(function()
	local _, hum, root = parts()
	if not hum then return end
	if on.InfJump then
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
	end
	if on.LongJump then
		root.AssemblyLinearVelocity = root.CFrame.LookVector * 90 + Vector3.new(0, 60, 0)
	end
end)

-- Server-triggered knockback (Velocity cheat ignores it)
if remote then
	remote.OnClientEvent:Connect(function(kind)
		if kind == "knockback" then
			local _, _, root = parts()
			if root and not on.Velocity then
				root.AssemblyLinearVelocity = -root.CFrame.LookVector * 60 + Vector3.new(0, 25, 0)
			end
		end
	end)
end

-- reapply stateful cheats after respawn
player.CharacterAdded:Connect(function()
	task.wait(0.5)
	for _, c in cheats do
		if c.reapply and on[c.id] then c.toggle(true) end
	end
end)

---------------------------------------------------------------- Per-frame
RunService.Stepped:Connect(function(_, dt)
	local c, hum, root = parts()
	if not c then return end
	for _, ch in cheats do
		if ch.tick and on[ch.id] then ch.tick(dt, c, hum, root) end
	end
end)

-- AimAssist: nudges the camera toward the nearest target while right mouse is held
RunService:BindToRenderStep("CheatAimAssist", Enum.RenderPriority.Camera.Value + 1, function()
	if not on.AimAssist or not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then return end
	local t = nearestTarget(60)
	if not t then return end
	local cam = workspace.CurrentCamera
	cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(cam.CFrame.Position, t.Position), 0.15)
end)
