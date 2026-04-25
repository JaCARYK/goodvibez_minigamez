--!strict
-- MatchController — match flow UI.
-- Hub state: a clean ScreenGui with controls hint + portal queue updates routed to the
-- in-world plaques (stays minimal so the world is what you focus on).
-- Match state: title card → countdown → live HUD with timer + leaderboard.
-- Results state: full-screen scoreboard with high-score celebration.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local MatchController = {}
MatchController.__index = MatchController

local localPlayer = Players.LocalPlayer

function MatchController.new(weaponController, hud)
	local self = setmetatable({}, MatchController)
	self._weapon = weaponController
	self._hud = hud
	self._currentMapId = nil :: string?
	self._matchEndsAt = 0
	self:_buildUI()
	return self
end

function MatchController:_buildUI()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TouchgrassMatch"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 8
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	self.gui = gui

	-- ===== HUB INTRO BANNER =====
	local hubBanner = Instance.new("Frame")
	hubBanner.AnchorPoint = Vector2.new(0.5, 0)
	hubBanner.Position = UDim2.fromScale(0.5, 0.02)
	hubBanner.Size = UDim2.fromScale(0.6, 0.08)
	hubBanner.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	hubBanner.BackgroundTransparency = 0.25
	hubBanner.BorderSizePixel = 0
	hubBanner.ZIndex = 5
	hubBanner.Parent = gui
	local hbCorner = Instance.new("UICorner")
	hbCorner.CornerRadius = UDim.new(0, 12)
	hbCorner.Parent = hubBanner
	local hbStroke = Instance.new("UIStroke")
	hbStroke.Color = Color3.fromRGB(255, 220, 80)
	hbStroke.Thickness = 2
	hbStroke.Parent = hubBanner

	local hbTitle = Instance.new("TextLabel")
	hbTitle.BackgroundTransparency = 1
	hbTitle.Size = UDim2.fromScale(1, 0.55)
	hbTitle.Position = UDim2.fromScale(0, 0.05)
	hbTitle.Text = "TOUCH GRASS"
	hbTitle.TextColor3 = Color3.fromRGB(255, 220, 80)
	hbTitle.TextScaled = true
	hbTitle.Font = Enum.Font.LuckiestGuy
	hbTitle.ZIndex = 6
	hbTitle.Parent = hubBanner

	local hbSubtitle = Instance.new("TextLabel")
	hbSubtitle.BackgroundTransparency = 1
	hbSubtitle.Size = UDim2.fromScale(1, 0.35)
	hbSubtitle.Position = UDim2.fromScale(0, 0.6)
	hbSubtitle.Text = "WALK INTO A PORTAL TO QUEUE   ·   LEFT-CLICK TO FIRE"
	hbSubtitle.TextColor3 = Color3.fromRGB(220, 220, 235)
	hbSubtitle.TextScaled = true
	hbSubtitle.Font = Enum.Font.GothamBold
	hbSubtitle.ZIndex = 6
	hbSubtitle.Parent = hubBanner
	self.hubBanner = hubBanner

	-- ===== MATCH TITLE CARD (full screen on match start) =====
	local titleOverlay = Instance.new("Frame")
	titleOverlay.Size = UDim2.fromScale(1, 1)
	titleOverlay.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
	titleOverlay.BackgroundTransparency = 1
	titleOverlay.BorderSizePixel = 0
	titleOverlay.Visible = false
	titleOverlay.ZIndex = 50
	titleOverlay.Parent = gui

	local titleText = Instance.new("TextLabel")
	titleText.BackgroundTransparency = 1
	titleText.AnchorPoint = Vector2.new(0.5, 0.5)
	titleText.Position = UDim2.fromScale(0.5, 0.42)
	titleText.Size = UDim2.fromScale(0.85, 0.18)
	titleText.Text = ""
	titleText.TextColor3 = Color3.fromRGB(255, 255, 255)
	titleText.TextScaled = true
	titleText.Font = Enum.Font.LuckiestGuy
	titleText.TextStrokeTransparency = 0
	titleText.ZIndex = 51
	titleText.Parent = titleOverlay

	local subtitleText = Instance.new("TextLabel")
	subtitleText.BackgroundTransparency = 1
	subtitleText.AnchorPoint = Vector2.new(0.5, 0)
	subtitleText.Position = UDim2.fromScale(0.5, 0.55)
	subtitleText.Size = UDim2.fromScale(0.7, 0.06)
	subtitleText.Text = ""
	subtitleText.TextColor3 = Color3.fromRGB(220, 220, 235)
	subtitleText.TextScaled = true
	subtitleText.Font = Enum.Font.GothamBold
	subtitleText.ZIndex = 51
	subtitleText.Parent = titleOverlay

	local themeText = Instance.new("TextLabel")
	themeText.BackgroundTransparency = 1
	themeText.AnchorPoint = Vector2.new(0.5, 0)
	themeText.Position = UDim2.fromScale(0.5, 0.62)
	themeText.Size = UDim2.fromScale(0.5, 0.04)
	themeText.Text = ""
	themeText.TextColor3 = Color3.fromRGB(255, 220, 80)
	themeText.TextScaled = true
	themeText.Font = Enum.Font.GothamBold
	themeText.ZIndex = 51
	themeText.Parent = titleOverlay

	local countdownText = Instance.new("TextLabel")
	countdownText.BackgroundTransparency = 1
	countdownText.AnchorPoint = Vector2.new(0.5, 0)
	countdownText.Position = UDim2.fromScale(0.5, 0.7)
	countdownText.Size = UDim2.fromScale(0.3, 0.18)
	countdownText.Text = ""
	countdownText.TextColor3 = Color3.fromRGB(255, 220, 80)
	countdownText.TextScaled = true
	countdownText.Font = Enum.Font.LuckiestGuy
	countdownText.TextStrokeTransparency = 0
	countdownText.ZIndex = 51
	countdownText.Parent = titleOverlay

	self.titleOverlay = titleOverlay
	self.titleText = titleText
	self.subtitleText = subtitleText
	self.themeText = themeText
	self.countdownText = countdownText

	-- ===== MATCH HUD (timer, pad progress, leaderboard) =====
	local matchHUD = Instance.new("Frame")
	matchHUD.Size = UDim2.fromScale(1, 1)
	matchHUD.BackgroundTransparency = 1
	matchHUD.Visible = false
	matchHUD.ZIndex = 10
	matchHUD.Parent = gui

	local timerLabel = Instance.new("TextLabel")
	timerLabel.AnchorPoint = Vector2.new(0.5, 0)
	timerLabel.Position = UDim2.fromScale(0.5, 0.02)
	timerLabel.Size = UDim2.fromScale(0.18, 0.06)
	timerLabel.BackgroundTransparency = 1
	timerLabel.Text = "3:00"
	timerLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	timerLabel.TextScaled = true
	timerLabel.Font = Enum.Font.LuckiestGuy
	timerLabel.TextStrokeTransparency = 0
	timerLabel.ZIndex = 11
	timerLabel.Parent = matchHUD

	local padBar = Instance.new("Frame")
	padBar.AnchorPoint = Vector2.new(0.5, 0)
	padBar.Position = UDim2.fromScale(0.5, 0.09)
	padBar.Size = UDim2.fromScale(0.3, 0.025)
	padBar.BackgroundColor3 = Color3.fromRGB(40, 30, 60)
	padBar.BorderSizePixel = 0
	padBar.ZIndex = 11
	padBar.Parent = matchHUD
	local pbCorner = Instance.new("UICorner")
	pbCorner.CornerRadius = UDim.new(1, 0)
	pbCorner.Parent = padBar

	local padFill = Instance.new("Frame")
	padFill.Size = UDim2.fromScale(0, 1)
	padFill.BackgroundColor3 = Color3.fromRGB(80, 220, 90)
	padFill.BorderSizePixel = 0
	padFill.ZIndex = 12
	padFill.Parent = padBar
	local pfCorner = Instance.new("UICorner")
	pfCorner.CornerRadius = UDim.new(1, 0)
	pfCorner.Parent = padFill

	local padLabel = Instance.new("TextLabel")
	padLabel.AnchorPoint = Vector2.new(0.5, 0)
	padLabel.Position = UDim2.fromScale(0.5, 0.115)
	padLabel.Size = UDim2.fromScale(0.3, 0.03)
	padLabel.BackgroundTransparency = 1
	padLabel.Text = "TOUCH GRASS PROGRESS"
	padLabel.TextColor3 = Color3.fromRGB(220, 220, 235)
	padLabel.TextScaled = true
	padLabel.Font = Enum.Font.GothamBold
	padLabel.ZIndex = 11
	padLabel.Parent = matchHUD

	local leaderboard = Instance.new("Frame")
	leaderboard.AnchorPoint = Vector2.new(1, 0)
	leaderboard.Position = UDim2.fromScale(0.98, 0.1)
	leaderboard.Size = UDim2.fromScale(0.18, 0.32)
	leaderboard.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	leaderboard.BackgroundTransparency = 0.25
	leaderboard.BorderSizePixel = 0
	leaderboard.ZIndex = 11
	leaderboard.Parent = matchHUD
	local lbCorner = Instance.new("UICorner")
	lbCorner.CornerRadius = UDim.new(0, 8)
	lbCorner.Parent = leaderboard
	local lbStroke = Instance.new("UIStroke")
	lbStroke.Color = Color3.fromRGB(80, 70, 100)
	lbStroke.Thickness = 2
	lbStroke.Parent = leaderboard

	local lbHeader = Instance.new("TextLabel")
	lbHeader.BackgroundTransparency = 1
	lbHeader.Position = UDim2.fromScale(0, 0)
	lbHeader.Size = UDim2.fromScale(1, 0.15)
	lbHeader.Text = "LEADERBOARD"
	lbHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	lbHeader.TextScaled = true
	lbHeader.Font = Enum.Font.LuckiestGuy
	lbHeader.ZIndex = 12
	lbHeader.Parent = leaderboard

	local lbList = Instance.new("Frame")
	lbList.BackgroundTransparency = 1
	lbList.Position = UDim2.fromScale(0.04, 0.16)
	lbList.Size = UDim2.fromScale(0.92, 0.82)
	lbList.ZIndex = 12
	lbList.Parent = leaderboard
	local lbLayout = Instance.new("UIListLayout")
	lbLayout.SortOrder = Enum.SortOrder.LayoutOrder
	lbLayout.Padding = UDim.new(0, 4)
	lbLayout.Parent = lbList

	self.matchHUD = matchHUD
	self.timerLabel = timerLabel
	self.padFill = padFill
	self.lbList = lbList
	self.lbEntries = {} :: { TextLabel }

	-- ===== RESULTS SCREEN =====
	local results = Instance.new("Frame")
	results.Size = UDim2.fromScale(1, 1)
	results.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
	results.BackgroundTransparency = 0.05
	results.BorderSizePixel = 0
	results.Visible = false
	results.ZIndex = 60
	results.Parent = gui

	local resHeadline = Instance.new("TextLabel")
	resHeadline.BackgroundTransparency = 1
	resHeadline.AnchorPoint = Vector2.new(0.5, 0)
	resHeadline.Position = UDim2.fromScale(0.5, 0.18)
	resHeadline.Size = UDim2.fromScale(0.85, 0.16)
	resHeadline.Text = ""
	resHeadline.TextColor3 = Color3.fromRGB(255, 220, 80)
	resHeadline.TextScaled = true
	resHeadline.Font = Enum.Font.LuckiestGuy
	resHeadline.TextStrokeTransparency = 0
	resHeadline.ZIndex = 61
	resHeadline.Parent = results

	local yourScoreCaption = Instance.new("TextLabel")
	yourScoreCaption.BackgroundTransparency = 1
	yourScoreCaption.AnchorPoint = Vector2.new(0.5, 0)
	yourScoreCaption.Position = UDim2.fromScale(0.5, 0.4)
	yourScoreCaption.Size = UDim2.fromScale(0.4, 0.05)
	yourScoreCaption.Text = "YOUR SCORE"
	yourScoreCaption.TextColor3 = Color3.fromRGB(180, 180, 200)
	yourScoreCaption.TextScaled = true
	yourScoreCaption.Font = Enum.Font.GothamBold
	yourScoreCaption.ZIndex = 61
	yourScoreCaption.Parent = results

	local yourScoreText = Instance.new("TextLabel")
	yourScoreText.BackgroundTransparency = 1
	yourScoreText.AnchorPoint = Vector2.new(0.5, 0)
	yourScoreText.Position = UDim2.fromScale(0.5, 0.45)
	yourScoreText.Size = UDim2.fromScale(0.5, 0.16)
	yourScoreText.Text = ""
	yourScoreText.TextColor3 = Color3.fromRGB(255, 255, 255)
	yourScoreText.TextScaled = true
	yourScoreText.Font = Enum.Font.LuckiestGuy
	yourScoreText.TextStrokeTransparency = 0
	yourScoreText.ZIndex = 61
	yourScoreText.Parent = results

	local highScoreText = Instance.new("TextLabel")
	highScoreText.BackgroundTransparency = 1
	highScoreText.AnchorPoint = Vector2.new(0.5, 0)
	highScoreText.Position = UDim2.fromScale(0.5, 0.66)
	highScoreText.Size = UDim2.fromScale(0.6, 0.06)
	highScoreText.Text = ""
	highScoreText.TextColor3 = Color3.fromRGB(255, 220, 80)
	highScoreText.TextScaled = true
	highScoreText.Font = Enum.Font.GothamBold
	highScoreText.ZIndex = 61
	highScoreText.Parent = results

	local returnText = Instance.new("TextLabel")
	returnText.BackgroundTransparency = 1
	returnText.AnchorPoint = Vector2.new(0.5, 1)
	returnText.Position = UDim2.fromScale(0.5, 0.88)
	returnText.Size = UDim2.fromScale(0.4, 0.05)
	returnText.Text = "RETURNING TO HUB..."
	returnText.TextColor3 = Color3.fromRGB(180, 180, 200)
	returnText.TextScaled = true
	returnText.Font = Enum.Font.GothamBold
	returnText.ZIndex = 61
	returnText.Parent = results

	self.resultsOverlay = results
	self.resHeadline = resHeadline
	self.yourScoreText = yourScoreText
	self.highScoreText = highScoreText
end

function MatchController:start()
	-- Refresh portal plaques live.
	Remotes.event("PortalsUpdated").OnClientEvent:Connect(function(payload)
		self:_updatePortalPlaques(payload)
	end)

	Remotes.event("MatchStart").OnClientEvent:Connect(function(payload)
		self:_onMatchStart(payload)
	end)

	Remotes.event("MatchUpdate").OnClientEvent:Connect(function(payload)
		self:_onMatchUpdate(payload)
	end)

	Remotes.event("MatchEnd").OnClientEvent:Connect(function(payload)
		self:_onMatchEnd(payload)
	end)
end

local function findPlaque(mapId: string): TextLabel?
	-- Look up the queue label inside the hub map's portal arch.
	local mapsFolder = Workspace:FindFirstChild("Maps")
	if not mapsFolder then
		return nil
	end
	local hub = mapsFolder:FindFirstChild("HubMap")
	if not hub then
		return nil
	end
	local portal = hub:FindFirstChild("Portal_" .. mapId)
	if not portal then
		return nil
	end
	for _, descendant in portal:GetDescendants() do
		if descendant:IsA("TextLabel") and descendant.Name == "Queue" then
			return descendant
		end
	end
	return nil
end

function MatchController:_updatePortalPlaques(payload)
	if typeof(payload) ~= "table" then
		return
	end
	for _, entry in payload do
		local label = findPlaque(entry.mapId)
		if label then
			local count = #entry.queued
			label.Text = count == 0 and "0 QUEUED" or string.format("%d QUEUED", count)
		end
	end
end

function MatchController:_onMatchStart(payload)
	self._currentMapId = payload.mapId
	self._matchEndsAt = payload.endsAt or 0

	-- Hide hub banner during match.
	self.hubBanner.Visible = false

	-- Title card sequence.
	self.titleOverlay.Visible = true
	self.titleOverlay.BackgroundTransparency = 0.05
	self.titleText.Text = payload.title or "MATCH"
	self.titleText.TextColor3 = (Maps.META[payload.mapId] and Maps.META[payload.mapId].color) or Color3.fromRGB(255, 255, 255)
	self.subtitleText.Text = payload.subtitle or ""
	self.themeText.Text = "THEME · " .. (payload.theme or "")

	-- Animated countdown if startingAt is in the future.
	local secondsToGo = math.max(0, math.floor((payload.startingAt or os.time()) - os.time()))
	for i = secondsToGo, 1, -1 do
		self.countdownText.Text = tostring(i)
		self.countdownText.TextTransparency = 0
		self.countdownText.Size = UDim2.fromScale(0.4, 0.22)
		TweenService
			:Create(
				self.countdownText,
				TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Size = UDim2.fromScale(0.3, 0.18), TextTransparency = 1 }
			)
			:Play()
		task.wait(1)
	end
	self.countdownText.Text = "GO!"
	self.countdownText.TextTransparency = 0

	-- Slide overlay out.
	task.wait(0.4)
	TweenService:Create(self.titleOverlay, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	TweenService:Create(self.titleText, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	TweenService:Create(self.subtitleText, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	TweenService:Create(self.themeText, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	TweenService:Create(self.countdownText, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	task.wait(0.4)
	self.titleOverlay.Visible = false
	self.titleText.TextTransparency = 0
	self.subtitleText.TextTransparency = 0
	self.themeText.TextTransparency = 0

	-- Activate live HUD + weapon.
	self.matchHUD.Visible = true
	self._weapon:setEnabled(true)
	self._hud:setInMatch(true)
end

function MatchController:_onMatchUpdate(payload)
	if not payload or payload.mapId ~= self._currentMapId then
		return
	end
	local state = payload.state or {}

	-- Timer tick.
	local endsAt = state.endsAt or self._matchEndsAt
	if endsAt > 0 then
		local remaining = math.max(0, endsAt - os.time())
		local mins = math.floor(remaining / 60)
		local secs = remaining % 60
		self.timerLabel.Text = string.format("%d:%02d", mins, secs)
	end

	-- Pad fill (Tower-specific but harmless when state.leaderboard is missing).
	local leaderboard = state.leaderboard
	local target = state.padHoldTarget or 10
	if leaderboard then
		-- Find local player in leaderboard.
		local me
		for _, row in leaderboard do
			if row.name == localPlayer.Name then
				me = row
				break
			end
		end
		if me then
			self.padFill.Size = UDim2.fromScale(math.clamp(me.time / target, 0, 1), 1)
		end

		-- Sort and render top 6.
		table.sort(leaderboard, function(a, b)
			return a.time > b.time
		end)

		-- Recycle children — easier to just nuke + rebuild because it's small.
		for _, child in self.lbList:GetChildren() do
			if child:IsA("TextLabel") then
				child:Destroy()
			end
		end
		self.lbEntries = {}

		for i = 1, math.min(#leaderboard, 6) do
			local entry = leaderboard[i]
			local row = Instance.new("TextLabel")
			row.BackgroundTransparency = 1
			row.Size = UDim2.new(1, 0, 0, 22)
			row.Text = string.format("%d. %s — %.1fs", i, entry.name, entry.time)
			row.TextColor3 = entry.name == localPlayer.Name and Color3.fromRGB(255, 220, 80)
				or Color3.fromRGB(220, 220, 235)
			row.Font = Enum.Font.GothamBold
			row.TextScaled = true
			row.TextXAlignment = Enum.TextXAlignment.Left
			row.LayoutOrder = i
			row.ZIndex = 13
			row.Parent = self.lbList
			table.insert(self.lbEntries, row)
		end
	end
end

function MatchController:_onMatchEnd(payload)
	self._currentMapId = nil
	self._weapon:setEnabled(false)
	self._hud:setInMatch(false)

	-- Drop match HUD.
	self.matchHUD.Visible = false

	-- Show results.
	self.resultsOverlay.Visible = true
	self.resHeadline.Text = payload.headline or "MATCH OVER"
	self.yourScoreText.Text = tostring(payload.yourScore or 0)
	if payload.beatHighScore then
		self.highScoreText.Text = string.format("NEW BEST! · %d", payload.highScore)
		self.highScoreText.TextColor3 = Color3.fromRGB(80, 230, 120)
	else
		self.highScoreText.Text = string.format("BEST: %d", payload.highScore or 0)
		self.highScoreText.TextColor3 = Color3.fromRGB(255, 220, 80)
	end

	-- Hide after grace period and bring back hub banner.
	task.delay(6, function()
		self.resultsOverlay.Visible = false
		self.hubBanner.Visible = true
	end)
end

return MatchController
