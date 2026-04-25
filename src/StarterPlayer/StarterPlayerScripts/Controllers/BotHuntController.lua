--!strict
-- BotHuntController — UI for the social-deduction map.
-- Listens to BotHuntEvent (server -> client) and renders:
--   RoleReveal toast (briefly tells you whether you're a bot or human)
--   ChallengeStart color picker (6 buttons + countdown)
--   VoteStart player list (vote one suspect)
--   VoteReveal banner (who got kicked, who was a bot, who won)
-- Sends BotHuntAction (client -> server) for the actual picks/votes.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local BotHuntController = {}
BotHuntController.__index = BotHuntController

local localPlayer = Players.LocalPlayer

function BotHuntController.new()
	local self = setmetatable({}, BotHuntController)
	self._isBot = false
	self._currentChallengeId = nil :: number?
	self:_buildUI()
	return self
end

function BotHuntController:_buildUI()
	local gui = Instance.new("ScreenGui")
	gui.Name = "BotHuntUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 9
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	self.gui = gui

	-- ===== ROLE REVEAL TOAST =====
	local role = Instance.new("Frame")
	role.AnchorPoint = Vector2.new(0.5, 0.5)
	role.Position = UDim2.fromScale(0.5, 0.4)
	role.Size = UDim2.fromScale(0.5, 0.16)
	role.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	role.BorderSizePixel = 0
	role.Visible = false
	role.ZIndex = 60
	role.Parent = gui
	local rCorner = Instance.new("UICorner")
	rCorner.CornerRadius = UDim.new(0, 14)
	rCorner.Parent = role
	local rStroke = Instance.new("UIStroke")
	rStroke.Color = Color3.fromRGB(255, 220, 80)
	rStroke.Thickness = 4
	rStroke.Parent = role
	self.roleStroke = rStroke

	local roleLabel = Instance.new("TextLabel")
	roleLabel.BackgroundTransparency = 1
	roleLabel.Size = UDim2.fromScale(1, 1)
	roleLabel.Text = ""
	roleLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	roleLabel.TextScaled = true
	roleLabel.Font = Enum.Font.LuckiestGuy
	roleLabel.TextStrokeTransparency = 0
	roleLabel.ZIndex = 61
	roleLabel.Parent = role
	self.roleFrame = role
	self.roleLabel = roleLabel

	-- ===== CHALLENGE PICKER =====
	local challenge = Instance.new("Frame")
	challenge.AnchorPoint = Vector2.new(0.5, 1)
	challenge.Position = UDim2.fromScale(0.5, 0.95)
	challenge.Size = UDim2.fromScale(0.55, 0.18)
	challenge.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	challenge.BackgroundTransparency = 0.1
	challenge.BorderSizePixel = 0
	challenge.Visible = false
	challenge.ZIndex = 30
	challenge.Parent = gui
	local cCorner = Instance.new("UICorner")
	cCorner.CornerRadius = UDim.new(0, 12)
	cCorner.Parent = challenge
	local cStroke = Instance.new("UIStroke")
	cStroke.Color = Color3.fromRGB(255, 220, 80)
	cStroke.Thickness = 3
	cStroke.Parent = challenge

	local challengeHeader = Instance.new("TextLabel")
	challengeHeader.BackgroundTransparency = 1
	challengeHeader.Position = UDim2.fromScale(0, 0.05)
	challengeHeader.Size = UDim2.fromScale(1, 0.25)
	challengeHeader.Text = "PICK A COLOR"
	challengeHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	challengeHeader.TextScaled = true
	challengeHeader.Font = Enum.Font.LuckiestGuy
	challengeHeader.ZIndex = 31
	challengeHeader.Parent = challenge

	local optionsRow = Instance.new("Frame")
	optionsRow.BackgroundTransparency = 1
	optionsRow.AnchorPoint = Vector2.new(0.5, 1)
	optionsRow.Position = UDim2.fromScale(0.5, 0.95)
	optionsRow.Size = UDim2.fromScale(0.95, 0.6)
	optionsRow.ZIndex = 31
	optionsRow.Parent = challenge

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.Parent = optionsRow

	self.challengeFrame = challenge
	self.challengeHeader = challengeHeader
	self.challengeOptionsRow = optionsRow

	-- ===== VOTE OVERLAY =====
	local vote = Instance.new("Frame")
	vote.Size = UDim2.fromScale(1, 1)
	vote.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
	vote.BackgroundTransparency = 0.25
	vote.BorderSizePixel = 0
	vote.Visible = false
	vote.ZIndex = 40
	vote.Parent = gui

	local voteHeader = Instance.new("TextLabel")
	voteHeader.AnchorPoint = Vector2.new(0.5, 0)
	voteHeader.BackgroundTransparency = 1
	voteHeader.Position = UDim2.fromScale(0.5, 0.05)
	voteHeader.Size = UDim2.fromScale(0.7, 0.1)
	voteHeader.Text = "VOTE WHO'S THE BOT"
	voteHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	voteHeader.TextScaled = true
	voteHeader.Font = Enum.Font.LuckiestGuy
	voteHeader.TextStrokeTransparency = 0
	voteHeader.ZIndex = 41
	voteHeader.Parent = vote

	local voteSub = Instance.new("TextLabel")
	voteSub.AnchorPoint = Vector2.new(0.5, 0)
	voteSub.BackgroundTransparency = 1
	voteSub.Position = UDim2.fromScale(0.5, 0.15)
	voteSub.Size = UDim2.fromScale(0.6, 0.04)
	voteSub.Text = "TAP A NAME — WATCH THE COLORS THEY PICKED"
	voteSub.TextColor3 = Color3.fromRGB(220, 220, 235)
	voteSub.TextScaled = true
	voteSub.Font = Enum.Font.GothamBold
	voteSub.ZIndex = 41
	voteSub.Parent = vote

	local voteList = Instance.new("Frame")
	voteList.AnchorPoint = Vector2.new(0.5, 0)
	voteList.Position = UDim2.fromScale(0.5, 0.22)
	voteList.Size = UDim2.fromScale(0.5, 0.65)
	voteList.BackgroundTransparency = 1
	voteList.ZIndex = 41
	voteList.Parent = vote
	local listLayout = Instance.new("UIListLayout")
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 6)
	listLayout.Parent = voteList

	self.voteOverlay = vote
	self.voteList = voteList

	-- ===== REVEAL BANNER =====
	local reveal = Instance.new("Frame")
	reveal.AnchorPoint = Vector2.new(0.5, 0.5)
	reveal.Position = UDim2.fromScale(0.5, 0.5)
	reveal.Size = UDim2.fromScale(0.7, 0.32)
	reveal.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	reveal.BorderSizePixel = 0
	reveal.Visible = false
	reveal.ZIndex = 50
	reveal.Parent = gui
	local revCorner = Instance.new("UICorner")
	revCorner.CornerRadius = UDim.new(0, 14)
	revCorner.Parent = reveal
	local revStroke = Instance.new("UIStroke")
	revStroke.Color = Color3.fromRGB(255, 220, 80)
	revStroke.Thickness = 4
	revStroke.Parent = reveal

	local revHeader = Instance.new("TextLabel")
	revHeader.BackgroundTransparency = 1
	revHeader.AnchorPoint = Vector2.new(0.5, 0)
	revHeader.Position = UDim2.fromScale(0.5, 0.08)
	revHeader.Size = UDim2.fromScale(0.92, 0.3)
	revHeader.Text = ""
	revHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	revHeader.TextScaled = true
	revHeader.Font = Enum.Font.LuckiestGuy
	revHeader.TextStrokeTransparency = 0
	revHeader.ZIndex = 51
	revHeader.Parent = reveal

	local revBody = Instance.new("TextLabel")
	revBody.BackgroundTransparency = 1
	revBody.AnchorPoint = Vector2.new(0.5, 0)
	revBody.Position = UDim2.fromScale(0.5, 0.45)
	revBody.Size = UDim2.fromScale(0.92, 0.5)
	revBody.Text = ""
	revBody.TextColor3 = Color3.fromRGB(220, 220, 235)
	revBody.TextScaled = true
	revBody.TextWrapped = true
	revBody.Font = Enum.Font.GothamBold
	revBody.ZIndex = 51
	revBody.Parent = reveal

	self.revealFrame = reveal
	self.revealHeader = revHeader
	self.revealBody = revBody
end

function BotHuntController:start()
	Remotes.event("BotHuntEvent").OnClientEvent:Connect(function(payload)
		self:_onEvent(payload)
	end)
end

function BotHuntController:_onEvent(payload)
	if not payload or typeof(payload) ~= "table" then
		return
	end
	if payload.type == "RoleReveal" then
		self:_showRole(payload.isBot)
	elseif payload.type == "ChallengeStart" then
		self:_startChallenge(payload)
	elseif payload.type == "ChallengeReveal" then
		self:_endChallenge()
	elseif payload.type == "VoteStart" then
		self:_startVote(payload)
	elseif payload.type == "VoteReveal" then
		self:_showReveal(payload)
	elseif payload.type == "Phase" then
		-- We could swap ambient colors per phase here. Skipped for now.
	end
end

function BotHuntController:_showRole(isBot: boolean)
	self._isBot = isBot
	if isBot then
		self.roleLabel.Text = "YOU ARE A BOT\n· BLEND IN ·"
		self.roleStroke.Color = Color3.fromRGB(230, 70, 80)
	else
		self.roleLabel.Text = "YOU ARE HUMAN\n· FIND THE BOTS ·"
		self.roleStroke.Color = Color3.fromRGB(80, 220, 130)
	end
	self.roleFrame.Visible = true
	self.roleFrame.BackgroundTransparency = 1
	TweenService:Create(self.roleFrame, TweenInfo.new(0.3), { BackgroundTransparency = 0 }):Play()
	task.delay(3.5, function()
		TweenService:Create(self.roleFrame, TweenInfo.new(0.3), { BackgroundTransparency = 1 }):Play()
		task.delay(0.3, function()
			self.roleFrame.Visible = false
		end)
	end)
end

function BotHuntController:_startChallenge(payload)
	if self._isBot then
		-- Bots can't override their auto-pick; show a hint instead.
		self.challengeHeader.Text = "BOTS CAN'T PICK · ACT NORMAL"
		for _, child in self.challengeOptionsRow:GetChildren() do
			if not child:IsA("UIListLayout") then
				child:Destroy()
			end
		end
		self.challengeFrame.Visible = true
		task.delay(7, function()
			self.challengeFrame.Visible = false
		end)
		return
	end

	self._currentChallengeId = payload.id
	self.challengeHeader.Text = "PICK A COLOR · " .. tostring(math.max(0, payload.endsAt - os.time())) .. "s"

	for _, child in self.challengeOptionsRow:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end

	for i, opt in payload.options do
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.fromScale(0.14, 0.92)
		btn.BackgroundColor3 = opt.color
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = true
		btn.Text = opt.name
		btn.TextColor3 = Color3.fromRGB(20, 18, 30)
		btn.Font = Enum.Font.LuckiestGuy
		btn.TextScaled = true
		btn.ZIndex = 32
		btn.LayoutOrder = i
		btn.Parent = self.challengeOptionsRow
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 6)
		c.Parent = btn
		btn.MouseButton1Click:Connect(function()
			if not self._currentChallengeId then
				return
			end
			Remotes.event("BotHuntAction"):FireServer({
				type = "ChallengePick",
				id = self._currentChallengeId,
				optionIdx = i,
			})
			-- Disable further picks for this challenge.
			for _, sibling in self.challengeOptionsRow:GetChildren() do
				if sibling:IsA("TextButton") then
					sibling.AutoButtonColor = false
					sibling.BackgroundColor3 = sibling.BackgroundColor3:Lerp(Color3.fromRGB(60, 60, 80), 0.7)
				end
			end
			btn.BackgroundColor3 = opt.color
			self.challengeHeader.Text = "LOCKED IN · " .. opt.name
		end)
	end

	self.challengeFrame.Visible = true
	-- Tick header countdown.
	task.spawn(function()
		while self.challengeFrame.Visible and self._currentChallengeId == payload.id do
			local remaining = math.max(0, payload.endsAt - os.time())
			if not self.challengeHeader.Text:find("LOCKED") then
				self.challengeHeader.Text = string.format("PICK A COLOR · %ds", remaining)
			end
			if remaining <= 0 then
				break
			end
			task.wait(0.5)
		end
	end)
end

function BotHuntController:_endChallenge()
	self._currentChallengeId = nil
	self.challengeFrame.Visible = false
end

function BotHuntController:_startVote(payload)
	for _, child in self.voteList:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end

	for i, candidate in payload.candidates do
		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, 0, 0, 50)
		btn.BackgroundColor3 = Color3.fromRGB(40, 30, 60)
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = true
		btn.Text = candidate.displayName .. "  (@" .. candidate.name .. ")"
		btn.TextColor3 = Color3.fromRGB(255, 255, 255)
		btn.Font = Enum.Font.LuckiestGuy
		btn.TextScaled = true
		btn.LayoutOrder = i
		btn.ZIndex = 42
		btn.Parent = self.voteList
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 6)
		c.Parent = btn
		btn.MouseButton1Click:Connect(function()
			Remotes.event("BotHuntAction"):FireServer({
				type = "VoteCast",
				targetUserId = candidate.userId,
			})
			for _, sibling in self.voteList:GetChildren() do
				if sibling:IsA("TextButton") then
					sibling.AutoButtonColor = false
					sibling.BackgroundColor3 = Color3.fromRGB(40, 30, 60)
				end
			end
			btn.BackgroundColor3 = Color3.fromRGB(80, 200, 255)
		end)
	end

	self.voteOverlay.Visible = true
	-- Auto-hide when reveal arrives.
end

function BotHuntController:_showReveal(payload)
	self.voteOverlay.Visible = false
	self.revealHeader.Text = payload.playersWon and "HUMANS EXPOSED THE BOTS" or "BOTS BLENDED IN"
	self.revealHeader.TextColor3 = payload.playersWon and Color3.fromRGB(80, 220, 130) or Color3.fromRGB(255, 90, 110)

	local lines = {}
	if payload.bots and #payload.bots > 0 then
		local botNames = {}
		for _, uid in payload.bots do
			local p = Players:GetPlayerByUserId(uid)
			if p then
				table.insert(botNames, p.DisplayName)
			end
		end
		table.insert(lines, "BOTS WERE: " .. table.concat(botNames, ", "))
	end
	if payload.kicked and #payload.kicked > 0 then
		local kickedNames = {}
		for _, uid in payload.kicked do
			local p = Players:GetPlayerByUserId(uid)
			if p then
				table.insert(kickedNames, p.DisplayName)
			end
		end
		table.insert(lines, "KICKED: " .. table.concat(kickedNames, ", "))
	end
	self.revealBody.Text = table.concat(lines, "\n")

	self.revealFrame.Visible = true
	task.delay(7, function()
		self.revealFrame.Visible = false
	end)
end

return BotHuntController
