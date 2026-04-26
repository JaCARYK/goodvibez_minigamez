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
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local MatchController = {}
MatchController.__index = MatchController

local localPlayer = Players.LocalPlayer

function MatchController.new(weaponController, hud, paintController)
	local self = setmetatable({}, MatchController)
	self._weapon = weaponController
	self._hud = hud
	self._paint = paintController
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
	hbTitle.Text = "GOOD VIBEZ MINIGAMEZ"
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

	-- Layout during the tutorial / countdown window:
	--   title    @ ~18%
	--   subtitle @ ~32%
	--   theme    @ ~38%
	--   tutorial @ ~46% (header + multi-line body — fills the middle)
	--   countdown@ ~80% (smaller than before since tutorial owns the middle)
	local titleText = Instance.new("TextLabel")
	titleText.BackgroundTransparency = 1
	titleText.AnchorPoint = Vector2.new(0.5, 0.5)
	titleText.Position = UDim2.fromScale(0.5, 0.18)
	titleText.Size = UDim2.fromScale(0.85, 0.14)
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
	subtitleText.Position = UDim2.fromScale(0.5, 0.28)
	subtitleText.Size = UDim2.fromScale(0.7, 0.045)
	subtitleText.Text = ""
	subtitleText.TextColor3 = Color3.fromRGB(220, 220, 235)
	subtitleText.TextScaled = true
	subtitleText.Font = Enum.Font.GothamBold
	subtitleText.ZIndex = 51
	subtitleText.Parent = titleOverlay

	local themeText = Instance.new("TextLabel")
	themeText.BackgroundTransparency = 1
	themeText.AnchorPoint = Vector2.new(0.5, 0)
	themeText.Position = UDim2.fromScale(0.5, 0.34)
	themeText.Size = UDim2.fromScale(0.5, 0.035)
	themeText.Text = ""
	themeText.TextColor3 = Color3.fromRGB(255, 220, 80)
	themeText.TextScaled = true
	themeText.Font = Enum.Font.GothamBold
	themeText.ZIndex = 51
	themeText.Parent = titleOverlay

	-- Tutorial block — populated per match with the map's objective + controls
	-- so every player gets the same 5s explainer before GO.
	local tutorialFrame = Instance.new("Frame")
	tutorialFrame.AnchorPoint = Vector2.new(0.5, 0)
	tutorialFrame.Position = UDim2.fromScale(0.5, 0.4)
	tutorialFrame.Size = UDim2.fromScale(0.66, 0.32)
	tutorialFrame.BackgroundColor3 = Color3.fromRGB(28, 24, 44)
	tutorialFrame.BackgroundTransparency = 0.1
	tutorialFrame.BorderSizePixel = 0
	tutorialFrame.ZIndex = 51
	tutorialFrame.Parent = titleOverlay
	local tfCorner = Instance.new("UICorner")
	tfCorner.CornerRadius = UDim.new(0, 14)
	tfCorner.Parent = tutorialFrame
	local tfStroke = Instance.new("UIStroke")
	tfStroke.Color = Color3.fromRGB(255, 220, 80)
	tfStroke.Thickness = 2
	tfStroke.Parent = tutorialFrame

	local tutorialHeader = Instance.new("TextLabel")
	tutorialHeader.BackgroundTransparency = 1
	tutorialHeader.Position = UDim2.fromScale(0.04, 0.06)
	tutorialHeader.Size = UDim2.fromScale(0.92, 0.18)
	tutorialHeader.Text = "OBJECTIVE"
	tutorialHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	tutorialHeader.TextScaled = true
	tutorialHeader.Font = Enum.Font.LuckiestGuy
	tutorialHeader.ZIndex = 52
	tutorialHeader.Parent = tutorialFrame

	local tutorialBody = Instance.new("TextLabel")
	tutorialBody.BackgroundTransparency = 1
	tutorialBody.Position = UDim2.fromScale(0.05, 0.28)
	tutorialBody.Size = UDim2.fromScale(0.9, 0.66)
	tutorialBody.Text = ""
	tutorialBody.TextColor3 = Color3.fromRGB(235, 235, 245)
	tutorialBody.TextScaled = true
	tutorialBody.TextWrapped = true
	tutorialBody.Font = Enum.Font.GothamBold
	tutorialBody.TextXAlignment = Enum.TextXAlignment.Left
	tutorialBody.TextYAlignment = Enum.TextYAlignment.Top
	tutorialBody.ZIndex = 52
	tutorialBody.Parent = tutorialFrame

	local countdownText = Instance.new("TextLabel")
	countdownText.BackgroundTransparency = 1
	countdownText.AnchorPoint = Vector2.new(0.5, 0)
	countdownText.Position = UDim2.fromScale(0.5, 0.78)
	countdownText.Size = UDim2.fromScale(0.22, 0.14)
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
	self.tutorialFrame = tutorialFrame
	self.tutorialHeader = tutorialHeader
	self.tutorialBody = tutorialBody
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

	-- Tower BREATHE meter. Sits front-and-center because it IS the lesson —
	-- the win condition is "stay disconnected long enough to feel it". The
	-- bar is big, the affirmation underneath cycles as the hold fills, and
	-- the time-left readout sits inside the bar so the player always knows
	-- where they are in the 10-second hold.
	local padBar = Instance.new("Frame")
	padBar.AnchorPoint = Vector2.new(0.5, 0)
	padBar.Position = UDim2.fromScale(0.5, 0.085)
	padBar.Size = UDim2.fromScale(0.4, 0.05)
	padBar.BackgroundColor3 = Color3.fromRGB(28, 24, 40)
	padBar.BackgroundTransparency = 0.1
	padBar.BorderSizePixel = 0
	padBar.ZIndex = 11
	padBar.Parent = matchHUD
	local pbCorner = Instance.new("UICorner")
	pbCorner.CornerRadius = UDim.new(1, 0)
	pbCorner.Parent = padBar
	local pbStroke = Instance.new("UIStroke")
	pbStroke.Color = Color3.fromRGB(120, 220, 100)
	pbStroke.Thickness = 2
	pbStroke.Parent = padBar

	local padFill = Instance.new("Frame")
	padFill.Size = UDim2.fromScale(0, 1)
	padFill.BackgroundColor3 = Color3.fromRGB(80, 220, 90)
	padFill.BorderSizePixel = 0
	padFill.ZIndex = 12
	padFill.Parent = padBar
	local pfCorner = Instance.new("UICorner")
	pfCorner.CornerRadius = UDim.new(1, 0)
	pfCorner.Parent = padFill

	-- Time-left readout overlaid on the bar.
	local padTime = Instance.new("TextLabel")
	padTime.BackgroundTransparency = 1
	padTime.Size = UDim2.fromScale(1, 1)
	padTime.Text = "0.0 / 10s"
	padTime.TextColor3 = Color3.fromRGB(255, 255, 255)
	padTime.TextScaled = true
	padTime.TextStrokeTransparency = 0
	padTime.Font = Enum.Font.LuckiestGuy
	padTime.ZIndex = 13
	padTime.Parent = padBar

	-- Tower-only caption under the bar. Switches between the BREATHE
	-- header and the rotating affirmation as hold progresses. Parented to
	-- padBar so it shares the bar's visibility toggle (off for Block Party
	-- + other modes).
	local padLabel = Instance.new("TextLabel")
	padLabel.AnchorPoint = Vector2.new(0.5, 0)
	padLabel.Position = UDim2.new(0.5, 0, 1, 6)
	padLabel.Size = UDim2.new(1, 0, 0, 26)
	padLabel.BackgroundTransparency = 1
	padLabel.Text = "🌱  BREATHE"
	padLabel.TextColor3 = Color3.fromRGB(120, 220, 120)
	padLabel.TextScaled = true
	padLabel.Font = Enum.Font.LuckiestGuy
	padLabel.TextStrokeTransparency = 0
	padLabel.ZIndex = 11
	padLabel.Parent = padBar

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
	self.padTime = padTime
	self.padLabel = padLabel
	self.lbList = lbList
	self.lbEntries = {} :: { TextLabel }

	-- Tower level-up toast — pops up the FIRST time a player reaches each
	-- floor with a celebratory headline + bonus-points readout. Auto-hides
	-- after ~3s. Server gates the "first time" check, so falling/dying and
	-- climbing back never re-fires this.
	local levelUpToast = Instance.new("Frame")
	levelUpToast.Name = "TowerLevelUpToast"
	levelUpToast.AnchorPoint = Vector2.new(0.5, 0.5)
	levelUpToast.Position = UDim2.fromScale(0.5, 0.32)
	levelUpToast.Size = UDim2.fromScale(0.55, 0.18)
	levelUpToast.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	levelUpToast.BackgroundTransparency = 0.08
	levelUpToast.BorderSizePixel = 0
	levelUpToast.Visible = false
	levelUpToast.ZIndex = 70
	levelUpToast.Parent = matchHUD
	local lutCorner = Instance.new("UICorner")
	lutCorner.CornerRadius = UDim.new(0, 18)
	lutCorner.Parent = levelUpToast
	local lutStroke = Instance.new("UIStroke")
	lutStroke.Color = Color3.fromRGB(255, 220, 80)
	lutStroke.Thickness = 3
	lutStroke.Parent = levelUpToast

	local lutHeadline = Instance.new("TextLabel")
	lutHeadline.BackgroundTransparency = 1
	lutHeadline.AnchorPoint = Vector2.new(0.5, 0)
	lutHeadline.Position = UDim2.fromScale(0.5, 0.1)
	lutHeadline.Size = UDim2.fromScale(0.92, 0.55)
	lutHeadline.Text = "GOOD JOB!"
	lutHeadline.TextColor3 = Color3.fromRGB(255, 220, 80)
	lutHeadline.TextScaled = true
	lutHeadline.TextWrapped = true
	lutHeadline.Font = Enum.Font.LuckiestGuy
	lutHeadline.TextStrokeTransparency = 0
	lutHeadline.ZIndex = 71
	lutHeadline.Parent = levelUpToast

	local lutPoints = Instance.new("TextLabel")
	lutPoints.BackgroundTransparency = 1
	lutPoints.AnchorPoint = Vector2.new(0.5, 1)
	lutPoints.Position = UDim2.fromScale(0.5, 0.94)
	lutPoints.Size = UDim2.fromScale(0.6, 0.28)
	lutPoints.Text = "+100 POINTS"
	lutPoints.TextColor3 = Color3.fromRGB(120, 230, 140)
	lutPoints.TextScaled = true
	lutPoints.Font = Enum.Font.LuckiestGuy
	lutPoints.TextStrokeTransparency = 0
	lutPoints.ZIndex = 71
	lutPoints.Parent = levelUpToast

	self.levelUpToast = levelUpToast
	self.levelUpHeadline = lutHeadline
	self.levelUpPoints = lutPoints
	self._levelUpToken = 0

	-- NOTIFICATIONS press-E-to-ignore prompt. Server freezes the player's
	-- movement on banner contact and pushes NotificationEngage; this prompt
	-- shows the banner's text + the [E] action, and the keyboard handler
	-- below fires the NotificationDismiss remote to release them.
	local notifPrompt = Instance.new("Frame")
	notifPrompt.Name = "NotificationPrompt"
	notifPrompt.AnchorPoint = Vector2.new(0.5, 1)
	notifPrompt.Position = UDim2.fromScale(0.5, 0.78)
	notifPrompt.Size = UDim2.fromScale(0.42, 0.16)
	notifPrompt.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	notifPrompt.BackgroundTransparency = 0.08
	notifPrompt.BorderSizePixel = 0
	notifPrompt.Visible = false
	notifPrompt.ZIndex = 72
	notifPrompt.Parent = matchHUD
	local npCorner = Instance.new("UICorner")
	npCorner.CornerRadius = UDim.new(0, 14)
	npCorner.Parent = notifPrompt
	local npStroke = Instance.new("UIStroke")
	npStroke.Color = Color3.fromRGB(230, 60, 60)
	npStroke.Thickness = 3
	npStroke.Parent = notifPrompt

	local notifTextLine = Instance.new("TextLabel")
	notifTextLine.BackgroundTransparency = 1
	notifTextLine.AnchorPoint = Vector2.new(0.5, 0)
	notifTextLine.Position = UDim2.fromScale(0.5, 0.08)
	notifTextLine.Size = UDim2.fromScale(0.92, 0.4)
	notifTextLine.Text = "🔔 BREAKING NEWS!"
	notifTextLine.TextColor3 = Color3.fromRGB(255, 230, 230)
	notifTextLine.TextScaled = true
	notifTextLine.TextWrapped = true
	notifTextLine.Font = Enum.Font.GothamBold
	notifTextLine.TextStrokeTransparency = 0.4
	notifTextLine.ZIndex = 73
	notifTextLine.Parent = notifPrompt

	local notifAction = Instance.new("TextLabel")
	notifAction.BackgroundTransparency = 1
	notifAction.AnchorPoint = Vector2.new(0.5, 1)
	notifAction.Position = UDim2.fromScale(0.5, 0.94)
	notifAction.Size = UDim2.fromScale(0.92, 0.45)
	notifAction.Text = "PRESS [E] TO IGNORE"
	notifAction.TextColor3 = Color3.fromRGB(255, 220, 80)
	notifAction.TextScaled = true
	notifAction.Font = Enum.Font.LuckiestGuy
	notifAction.TextStrokeTransparency = 0
	notifAction.ZIndex = 73
	notifAction.Parent = notifPrompt

	self.notifPrompt = notifPrompt
	self.notifText = notifTextLine

	-- ===== BLOCK PARTY HUD (FRIEND health + confidence + waypoint progress) =====
	local bpHUD = Instance.new("Frame")
	bpHUD.AnchorPoint = Vector2.new(0.5, 0)
	bpHUD.Position = UDim2.fromScale(0.5, 0.085)
	bpHUD.Size = UDim2.fromScale(0.5, 0.11)
	bpHUD.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	bpHUD.BackgroundTransparency = 0.2
	bpHUD.BorderSizePixel = 0
	bpHUD.Visible = false
	bpHUD.ZIndex = 11
	bpHUD.Parent = matchHUD
	local bpCorner = Instance.new("UICorner")
	bpCorner.CornerRadius = UDim.new(0, 8)
	bpCorner.Parent = bpHUD
	local bpStroke = Instance.new("UIStroke")
	bpStroke.Color = Color3.fromRGB(255, 130, 200)
	bpStroke.Thickness = 2
	bpStroke.Parent = bpHUD

	-- Helper: builds a track + fill + caption row.
	local function buildBar(parent: Instance, yScale: number, fillColor: Color3, captionDefault: string)
		local track = Instance.new("Frame")
		track.AnchorPoint = Vector2.new(0, 0.5)
		track.Position = UDim2.fromScale(0.04, yScale)
		track.Size = UDim2.fromScale(0.55, 0.36)
		track.BackgroundColor3 = Color3.fromRGB(40, 30, 60)
		track.BorderSizePixel = 0
		track.ZIndex = 12
		track.Parent = parent
		local tc = Instance.new("UICorner")
		tc.CornerRadius = UDim.new(1, 0)
		tc.Parent = track

		local fill = Instance.new("Frame")
		fill.Size = UDim2.fromScale(1, 1)
		fill.BackgroundColor3 = fillColor
		fill.BorderSizePixel = 0
		fill.ZIndex = 13
		fill.Parent = track
		local fc = Instance.new("UICorner")
		fc.CornerRadius = UDim.new(1, 0)
		fc.Parent = fill

		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Text = captionDefault
		label.TextColor3 = Color3.fromRGB(255, 255, 255)
		label.TextScaled = true
		label.Font = Enum.Font.LuckiestGuy
		label.TextStrokeTransparency = 0
		label.ZIndex = 14
		label.Parent = track

		return fill, label
	end

	local friendHpFill, friendHpLabel = buildBar(bpHUD, 0.3, Color3.fromRGB(255, 130, 200), "FRIEND HP")
	local confidenceFill, confidenceLabel = buildBar(bpHUD, 0.7, Color3.fromRGB(120, 230, 255), "CONFIDENCE")

	local progressLabel = Instance.new("TextLabel")
	progressLabel.AnchorPoint = Vector2.new(1, 0.5)
	progressLabel.Position = UDim2.fromScale(0.96, 0.5)
	progressLabel.Size = UDim2.fromScale(0.35, 0.7)
	progressLabel.BackgroundTransparency = 1
	progressLabel.Text = "0/0"
	progressLabel.TextColor3 = Color3.fromRGB(255, 220, 80)
	progressLabel.TextScaled = true
	progressLabel.Font = Enum.Font.LuckiestGuy
	progressLabel.TextStrokeTransparency = 0
	progressLabel.TextXAlignment = Enum.TextXAlignment.Right
	progressLabel.ZIndex = 12
	progressLabel.Parent = bpHUD

	self.bpHUD = bpHUD
	self.friendHpFill = friendHpFill
	self.friendHpLabel = friendHpLabel
	self.confidenceFill = confidenceFill
	self.confidenceLabel = confidenceLabel
	self.bpProgressLabel = progressLabel

	-- ===== ACTION PROMPT (proximity-driven [E] REASSURE / [F] WAVE OVER) =====
	local actionPrompt = Instance.new("Frame")
	actionPrompt.AnchorPoint = Vector2.new(0.5, 1)
	actionPrompt.Position = UDim2.fromScale(0.5, 0.78)
	actionPrompt.Size = UDim2.fromScale(0.22, 0.07)
	actionPrompt.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	actionPrompt.BackgroundTransparency = 0.15
	actionPrompt.BorderSizePixel = 0
	actionPrompt.Visible = false
	actionPrompt.ZIndex = 13
	actionPrompt.Parent = matchHUD
	local apCorner = Instance.new("UICorner")
	apCorner.CornerRadius = UDim.new(0, 10)
	apCorner.Parent = actionPrompt
	local apStroke = Instance.new("UIStroke")
	apStroke.Color = Color3.fromRGB(255, 220, 80)
	apStroke.Thickness = 2
	apStroke.Parent = actionPrompt

	local actionLabel = Instance.new("TextLabel")
	actionLabel.BackgroundTransparency = 1
	actionLabel.Size = UDim2.fromScale(0.94, 0.85)
	actionLabel.Position = UDim2.fromScale(0.03, 0.075)
	actionLabel.Text = "[E] REASSURE"
	actionLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	actionLabel.TextScaled = true
	actionLabel.Font = Enum.Font.LuckiestGuy
	actionLabel.TextStrokeTransparency = 0
	actionLabel.ZIndex = 14
	actionLabel.Parent = actionPrompt

	-- Cooldown sweep on the bottom edge of the action prompt.
	local cooldownTrack = Instance.new("Frame")
	cooldownTrack.AnchorPoint = Vector2.new(0.5, 1)
	cooldownTrack.Position = UDim2.fromScale(0.5, 1)
	cooldownTrack.Size = UDim2.fromScale(0.92, 0.12)
	cooldownTrack.BackgroundColor3 = Color3.fromRGB(40, 30, 60)
	cooldownTrack.BorderSizePixel = 0
	cooldownTrack.ZIndex = 14
	cooldownTrack.Parent = actionPrompt
	local cdtCorner = Instance.new("UICorner")
	cdtCorner.CornerRadius = UDim.new(1, 0)
	cdtCorner.Parent = cooldownTrack

	local cooldownFill = Instance.new("Frame")
	cooldownFill.Size = UDim2.fromScale(1, 1)
	cooldownFill.BackgroundColor3 = Color3.fromRGB(255, 220, 80)
	cooldownFill.BorderSizePixel = 0
	cooldownFill.ZIndex = 15
	cooldownFill.Parent = cooldownTrack
	local cdfCorner = Instance.new("UICorner")
	cdfCorner.CornerRadius = UDim.new(1, 0)
	cdfCorner.Parent = cooldownFill

	self.actionPrompt = actionPrompt
	self.actionLabel = actionLabel
	self.actionCooldownFill = cooldownFill

	-- ===== FEED HUD (team paint score bar) =====
	local feedHUD = Instance.new("Frame")
	feedHUD.AnchorPoint = Vector2.new(0.5, 0)
	feedHUD.Position = UDim2.fromScale(0.5, 0.16)
	feedHUD.Size = UDim2.fromScale(0.55, 0.05)
	feedHUD.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	feedHUD.BorderSizePixel = 0
	feedHUD.Visible = false
	feedHUD.ZIndex = 11
	feedHUD.Parent = matchHUD
	local feedCorner = Instance.new("UICorner")
	feedCorner.CornerRadius = UDim.new(0, 6)
	feedCorner.Parent = feedHUD

	local truthFill = Instance.new("Frame")
	truthFill.AnchorPoint = Vector2.new(0, 0.5)
	truthFill.Position = UDim2.fromScale(0, 0.5)
	truthFill.Size = UDim2.fromScale(0.5, 1)
	truthFill.BackgroundColor3 = Color3.fromRGB(80, 200, 255)
	truthFill.BorderSizePixel = 0
	truthFill.ZIndex = 12
	truthFill.Parent = feedHUD

	local hypeFill = Instance.new("Frame")
	hypeFill.AnchorPoint = Vector2.new(1, 0.5)
	hypeFill.Position = UDim2.fromScale(1, 0.5)
	hypeFill.Size = UDim2.fromScale(0.5, 1)
	hypeFill.BackgroundColor3 = Color3.fromRGB(255, 90, 200)
	hypeFill.BorderSizePixel = 0
	hypeFill.ZIndex = 12
	hypeFill.Parent = feedHUD

	local truthLabel = Instance.new("TextLabel")
	truthLabel.AnchorPoint = Vector2.new(0, 0.5)
	truthLabel.Position = UDim2.fromScale(0.02, 0.5)
	truthLabel.Size = UDim2.fromScale(0.4, 0.85)
	truthLabel.BackgroundTransparency = 1
	truthLabel.Text = "TRUTH 0%"
	truthLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	truthLabel.TextScaled = true
	truthLabel.Font = Enum.Font.LuckiestGuy
	truthLabel.TextStrokeTransparency = 0
	truthLabel.TextXAlignment = Enum.TextXAlignment.Left
	truthLabel.ZIndex = 13
	truthLabel.Parent = feedHUD

	local hypeLabel = Instance.new("TextLabel")
	hypeLabel.AnchorPoint = Vector2.new(1, 0.5)
	hypeLabel.Position = UDim2.fromScale(0.98, 0.5)
	hypeLabel.Size = UDim2.fromScale(0.4, 0.85)
	hypeLabel.BackgroundTransparency = 1
	hypeLabel.Text = "0% HYPE"
	hypeLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	hypeLabel.TextScaled = true
	hypeLabel.Font = Enum.Font.LuckiestGuy
	hypeLabel.TextStrokeTransparency = 0
	hypeLabel.TextXAlignment = Enum.TextXAlignment.Right
	hypeLabel.ZIndex = 13
	hypeLabel.Parent = feedHUD

	self.feedHUD = feedHUD
	self.feedTruthFill = truthFill
	self.feedHypeFill = hypeFill
	self.feedTruthLabel = truthLabel
	self.feedHypeLabel = hypeLabel

	-- ===== PROMPT BANNER (Block Party voting) =====
	local promptFrame = Instance.new("Frame")
	promptFrame.AnchorPoint = Vector2.new(0.5, 0)
	promptFrame.Position = UDim2.fromScale(0.5, 0.28)
	promptFrame.Size = UDim2.fromScale(0.7, 0.32)
	promptFrame.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	promptFrame.BackgroundTransparency = 0.1
	promptFrame.BorderSizePixel = 0
	promptFrame.Visible = false
	promptFrame.ZIndex = 14
	promptFrame.Parent = gui
	local pfCorner = Instance.new("UICorner")
	pfCorner.CornerRadius = UDim.new(0, 14)
	pfCorner.Parent = promptFrame
	local pfStroke = Instance.new("UIStroke")
	pfStroke.Color = Color3.fromRGB(255, 220, 80)
	pfStroke.Thickness = 3
	pfStroke.Parent = promptFrame

	local promptHeader = Instance.new("TextLabel")
	promptHeader.AnchorPoint = Vector2.new(0.5, 0)
	promptHeader.BackgroundTransparency = 1
	promptHeader.Position = UDim2.fromScale(0.5, 0.08)
	promptHeader.Size = UDim2.fromScale(0.9, 0.1)
	promptHeader.Text = "BULLY BLOCKING THE WAY · PRESS [1] [2] [3] [4]"
	promptHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	promptHeader.TextScaled = true
	promptHeader.Font = Enum.Font.LuckiestGuy
	promptHeader.ZIndex = 15
	promptHeader.Parent = promptFrame

	local promptQuestion = Instance.new("TextLabel")
	promptQuestion.AnchorPoint = Vector2.new(0.5, 0)
	promptQuestion.BackgroundTransparency = 1
	promptQuestion.Position = UDim2.fromScale(0.5, 0.2)
	promptQuestion.Size = UDim2.fromScale(0.92, 0.18)
	promptQuestion.Text = ""
	promptQuestion.TextColor3 = Color3.fromRGB(255, 255, 255)
	promptQuestion.TextScaled = true
	promptQuestion.TextWrapped = true
	promptQuestion.Font = Enum.Font.GothamBold
	promptQuestion.ZIndex = 15
	promptQuestion.Parent = promptFrame

	local optionsContainer = Instance.new("Frame")
	optionsContainer.AnchorPoint = Vector2.new(0.5, 1)
	optionsContainer.Position = UDim2.fromScale(0.5, 0.95)
	optionsContainer.Size = UDim2.fromScale(0.95, 0.55)
	optionsContainer.BackgroundTransparency = 1
	optionsContainer.ZIndex = 15
	optionsContainer.Parent = promptFrame
	local optGrid = Instance.new("UIGridLayout")
	optGrid.CellSize = UDim2.fromScale(0.485, 0.46)
	optGrid.CellPadding = UDim2.fromScale(0.01, 0.04)
	optGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	optGrid.VerticalAlignment = Enum.VerticalAlignment.Center
	optGrid.SortOrder = Enum.SortOrder.LayoutOrder
	optGrid.Parent = optionsContainer

	-- ===== TIMER BAR (drains green → red over the prompt deadline) =====
	local timerTrack = Instance.new("Frame")
	timerTrack.AnchorPoint = Vector2.new(0.5, 0)
	timerTrack.Position = UDim2.fromScale(0.5, 0)
	timerTrack.Size = UDim2.fromScale(1, 0.05)
	timerTrack.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	timerTrack.BorderSizePixel = 0
	timerTrack.ZIndex = 16
	timerTrack.Parent = promptFrame
	local ttCorner = Instance.new("UICorner")
	ttCorner.CornerRadius = UDim.new(0, 14)
	ttCorner.Parent = timerTrack

	local timerFill = Instance.new("Frame")
	timerFill.AnchorPoint = Vector2.new(0, 0.5)
	timerFill.Position = UDim2.fromScale(0, 0.5)
	timerFill.Size = UDim2.fromScale(1, 1)
	timerFill.BackgroundColor3 = Color3.fromRGB(80, 230, 120)
	timerFill.BorderSizePixel = 0
	timerFill.ZIndex = 17
	timerFill.Parent = timerTrack
	local tfCorner = Instance.new("UICorner")
	tfCorner.CornerRadius = UDim.new(0, 14)
	tfCorner.Parent = timerFill

	local promptTimerLabel = Instance.new("TextLabel")
	promptTimerLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	promptTimerLabel.Position = UDim2.fromScale(0.5, 0.5)
	promptTimerLabel.Size = UDim2.fromScale(0.3, 0.95)
	promptTimerLabel.BackgroundTransparency = 1
	promptTimerLabel.Text = ""
	promptTimerLabel.TextColor3 = Color3.fromRGB(20, 18, 30)
	promptTimerLabel.TextScaled = true
	promptTimerLabel.Font = Enum.Font.LuckiestGuy
	promptTimerLabel.ZIndex = 18
	promptTimerLabel.Parent = timerTrack

	-- ===== COMBO BADGE (top-right; shows incoming bully count + bonus) =====
	local comboBadge = Instance.new("Frame")
	comboBadge.AnchorPoint = Vector2.new(1, 0)
	-- Lives on the match HUD (not promptFrame) and sits ABOVE the prompt so
	-- it never covers the question text. Anchor bottom-right so it grows
	-- upward away from the prompt during pop animations.
	comboBadge.AnchorPoint = Vector2.new(1, 1)
	comboBadge.Position = UDim2.fromScale(0.84, 0.265)
	comboBadge.Size = UDim2.fromScale(0.13, 0.06)
	comboBadge.BackgroundColor3 = Color3.fromRGB(255, 90, 110)
	comboBadge.BorderSizePixel = 0
	comboBadge.Visible = false
	comboBadge.ZIndex = 17
	comboBadge.Parent = matchHUD
	local cbCorner = Instance.new("UICorner")
	cbCorner.CornerRadius = UDim.new(0, 8)
	cbCorner.Parent = comboBadge
	local cbStroke = Instance.new("UIStroke")
	cbStroke.Color = Color3.fromRGB(20, 18, 30)
	cbStroke.Thickness = 3
	cbStroke.Parent = comboBadge

	local comboLabel = Instance.new("TextLabel")
	comboLabel.BackgroundTransparency = 1
	comboLabel.Size = UDim2.fromScale(1, 1)
	comboLabel.Text = "x2 COMBO"
	comboLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	comboLabel.TextScaled = true
	comboLabel.Font = Enum.Font.LuckiestGuy
	comboLabel.TextStrokeTransparency = 0
	comboLabel.TextStrokeColor3 = Color3.fromRGB(20, 18, 30)
	comboLabel.ZIndex = 18
	comboLabel.Parent = comboBadge

	-- ===== SCORE POP ("+300 POINTS · NICE!") — floats up + fades on a correct
	-- answer. Anchored to the LEFT side so it doesn't compete with the
	-- prompt + combo badge stacked in the middle/right.
	local scorePop = Instance.new("TextLabel")
	scorePop.AnchorPoint = Vector2.new(0, 0.5)
	scorePop.Position = UDim2.fromScale(0.04, 0.7)
	scorePop.Size = UDim2.fromScale(0.32, 0.08)
	scorePop.BackgroundTransparency = 1
	scorePop.Text = ""
	scorePop.TextColor3 = Color3.fromRGB(255, 220, 80)
	scorePop.TextScaled = true
	scorePop.TextXAlignment = Enum.TextXAlignment.Left
	scorePop.Font = Enum.Font.LuckiestGuy
	scorePop.TextStrokeTransparency = 0
	scorePop.TextStrokeColor3 = Color3.fromRGB(20, 18, 30)
	scorePop.TextTransparency = 1
	scorePop.Visible = false
	scorePop.ZIndex = 19
	scorePop.Parent = matchHUD
	self.scorePop = scorePop

	-- ===== SCREEN FLASH (per-player resolve overlay: green=right, red=wrong) =====
	local screenFlash = Instance.new("Frame")
	screenFlash.Size = UDim2.fromScale(1, 1)
	screenFlash.Position = UDim2.fromScale(0, 0)
	screenFlash.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	screenFlash.BackgroundTransparency = 1
	screenFlash.BorderSizePixel = 0
	screenFlash.ZIndex = 95
	screenFlash.Parent = gui
	self.screenFlash = screenFlash

	-- ===== BYSTANDER HINT BANNER (appears above options when a hint fires) =====
	local hintBanner = Instance.new("Frame")
	hintBanner.AnchorPoint = Vector2.new(0.5, 0)
	hintBanner.Position = UDim2.fromScale(0.5, 0.385)
	hintBanner.Size = UDim2.fromScale(0.9, 0.075)
	hintBanner.BackgroundColor3 = Color3.fromRGB(255, 245, 220)
	hintBanner.BorderSizePixel = 0
	hintBanner.Visible = false
	hintBanner.ZIndex = 17
	hintBanner.Parent = promptFrame
	local hbCorner = Instance.new("UICorner")
	hbCorner.CornerRadius = UDim.new(0, 8)
	hbCorner.Parent = hintBanner
	local hbStroke = Instance.new("UIStroke")
	hbStroke.Color = Color3.fromRGB(40, 30, 60)
	hbStroke.Thickness = 2
	hbStroke.Parent = hintBanner

	local hintLabel = Instance.new("TextLabel")
	hintLabel.BackgroundTransparency = 1
	hintLabel.Size = UDim2.fromScale(0.95, 0.85)
	hintLabel.Position = UDim2.fromScale(0.025, 0.075)
	hintLabel.Text = ""
	hintLabel.TextColor3 = Color3.fromRGB(40, 30, 60)
	hintLabel.TextScaled = true
	hintLabel.Font = Enum.Font.GothamBold
	hintLabel.ZIndex = 18
	hintLabel.Parent = hintBanner

	self.promptFrame = promptFrame
	self.promptHeader = promptHeader
	self.promptQuestion = promptQuestion
	self.promptOptionsContainer = optionsContainer
	self.promptOptionFrames = {} :: { Frame }
	self.promptTimerFill = timerFill
	self.promptTimerLabel = promptTimerLabel
	self.comboBadge = comboBadge
	self.comboLabel = comboLabel
	self.hintBanner = hintBanner
	self.hintLabel = hintLabel
	self._timerConn = nil :: RBXScriptConnection?
	self._currentPromptStartedAt = 0
	self._currentPromptDuration = 0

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

	-- Left column: this match's individual stats.
	local yourScoreCaption = Instance.new("TextLabel")
	yourScoreCaption.BackgroundTransparency = 1
	yourScoreCaption.AnchorPoint = Vector2.new(0.5, 0)
	yourScoreCaption.Position = UDim2.fromScale(0.27, 0.4)
	yourScoreCaption.Size = UDim2.fromScale(0.36, 0.05)
	yourScoreCaption.Text = "YOUR SCORE"
	yourScoreCaption.TextColor3 = Color3.fromRGB(180, 180, 200)
	yourScoreCaption.TextScaled = true
	yourScoreCaption.Font = Enum.Font.GothamBold
	yourScoreCaption.ZIndex = 61
	yourScoreCaption.Parent = results

	local yourScoreText = Instance.new("TextLabel")
	yourScoreText.BackgroundTransparency = 1
	yourScoreText.AnchorPoint = Vector2.new(0.5, 0)
	yourScoreText.Position = UDim2.fromScale(0.27, 0.45)
	yourScoreText.Size = UDim2.fromScale(0.4, 0.16)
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
	highScoreText.Position = UDim2.fromScale(0.27, 0.66)
	highScoreText.Size = UDim2.fromScale(0.42, 0.06)
	highScoreText.Text = ""
	highScoreText.TextColor3 = Color3.fromRGB(255, 220, 80)
	highScoreText.TextScaled = true
	highScoreText.Font = Enum.Font.GothamBold
	highScoreText.ZIndex = 61
	highScoreText.Parent = results

	-- Right column: cross-match standings.
	local standingsPanel = Instance.new("Frame")
	standingsPanel.AnchorPoint = Vector2.new(0.5, 0)
	standingsPanel.Position = UDim2.fromScale(0.74, 0.38)
	standingsPanel.Size = UDim2.fromScale(0.38, 0.42)
	standingsPanel.BackgroundColor3 = Color3.fromRGB(28, 24, 40)
	standingsPanel.BackgroundTransparency = 0.15
	standingsPanel.BorderSizePixel = 0
	standingsPanel.ZIndex = 61
	standingsPanel.Parent = results
	local spCorner = Instance.new("UICorner")
	spCorner.CornerRadius = UDim.new(0, 12)
	spCorner.Parent = standingsPanel
	local spStroke = Instance.new("UIStroke")
	spStroke.Color = Color3.fromRGB(255, 220, 80)
	spStroke.Thickness = 2
	spStroke.Parent = standingsPanel

	local standingsHeader = Instance.new("TextLabel")
	standingsHeader.BackgroundTransparency = 1
	standingsHeader.Position = UDim2.fromScale(0, 0.04)
	standingsHeader.Size = UDim2.fromScale(1, 0.14)
	standingsHeader.Text = "SESSION STANDINGS"
	standingsHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	standingsHeader.TextScaled = true
	standingsHeader.Font = Enum.Font.LuckiestGuy
	standingsHeader.ZIndex = 62
	standingsHeader.Parent = standingsPanel

	local standingsList = Instance.new("Frame")
	standingsList.BackgroundTransparency = 1
	standingsList.Position = UDim2.fromScale(0.05, 0.2)
	standingsList.Size = UDim2.fromScale(0.9, 0.74)
	standingsList.ZIndex = 62
	standingsList.Parent = standingsPanel
	local stLayout = Instance.new("UIListLayout")
	stLayout.FillDirection = Enum.FillDirection.Vertical
	stLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stLayout.Padding = UDim.new(0, 4)
	stLayout.Parent = standingsList

	local returnText = Instance.new("TextLabel")
	returnText.BackgroundTransparency = 1
	returnText.AnchorPoint = Vector2.new(0.5, 1)
	returnText.Position = UDim2.fromScale(0.5, 0.94)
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
	self.standingsList = standingsList

	-- ===== CERTIFICATE SCREEN (shown after the player has completed all 4 maps) =====
	local cert = Instance.new("Frame")
	cert.Size = UDim2.fromScale(1, 1)
	cert.BackgroundColor3 = Color3.fromRGB(8, 6, 14)
	cert.BackgroundTransparency = 0.05
	cert.BorderSizePixel = 0
	cert.Visible = false
	cert.ZIndex = 80
	cert.Parent = gui

	local certCard = Instance.new("Frame")
	certCard.AnchorPoint = Vector2.new(0.5, 0.5)
	certCard.Position = UDim2.fromScale(0.5, 0.5)
	certCard.Size = UDim2.fromScale(0.62, 0.78)
	certCard.BackgroundColor3 = Color3.fromRGB(30, 26, 44)
	certCard.BorderSizePixel = 0
	certCard.ZIndex = 81
	certCard.Parent = cert
	local ccCorner = Instance.new("UICorner")
	ccCorner.CornerRadius = UDim.new(0, 18)
	ccCorner.Parent = certCard
	local ccStroke = Instance.new("UIStroke")
	ccStroke.Color = Color3.fromRGB(255, 220, 80)
	ccStroke.Thickness = 4
	ccStroke.Parent = certCard
	-- Inner border (decorative, like a real diploma).
	local ccInner = Instance.new("Frame")
	ccInner.AnchorPoint = Vector2.new(0.5, 0.5)
	ccInner.Position = UDim2.fromScale(0.5, 0.5)
	ccInner.Size = UDim2.new(1, -28, 1, -28)
	ccInner.BackgroundTransparency = 1
	ccInner.ZIndex = 82
	ccInner.Parent = certCard
	local ccInnerStroke = Instance.new("UIStroke")
	ccInnerStroke.Color = Color3.fromRGB(255, 220, 80)
	ccInnerStroke.Thickness = 1
	ccInnerStroke.Transparency = 0.5
	ccInnerStroke.Parent = ccInner
	local ccInnerCorner = Instance.new("UICorner")
	ccInnerCorner.CornerRadius = UDim.new(0, 12)
	ccInnerCorner.Parent = ccInner

	local certBrand = Instance.new("TextLabel")
	certBrand.BackgroundTransparency = 1
	certBrand.Position = UDim2.fromScale(0.05, 0.06)
	certBrand.Size = UDim2.fromScale(0.9, 0.07)
	certBrand.Text = "GOOD VIBEZ MINIGAMEZ · CIVILITY CHALLENGE"
	certBrand.TextColor3 = Color3.fromRGB(180, 180, 200)
	certBrand.TextScaled = true
	certBrand.Font = Enum.Font.GothamBold
	certBrand.ZIndex = 83
	certBrand.Parent = certCard

	local certTitle = Instance.new("TextLabel")
	certTitle.BackgroundTransparency = 1
	certTitle.Position = UDim2.fromScale(0.05, 0.13)
	certTitle.Size = UDim2.fromScale(0.9, 0.14)
	certTitle.Text = "CIVILITY CHAMPION"
	certTitle.TextColor3 = Color3.fromRGB(255, 220, 80)
	certTitle.TextScaled = true
	certTitle.Font = Enum.Font.LuckiestGuy
	certTitle.TextStrokeTransparency = 0.4
	certTitle.ZIndex = 83
	certTitle.Parent = certCard

	local certPresented = Instance.new("TextLabel")
	certPresented.BackgroundTransparency = 1
	certPresented.Position = UDim2.fromScale(0.05, 0.28)
	certPresented.Size = UDim2.fromScale(0.9, 0.05)
	certPresented.Text = "presented to"
	certPresented.TextColor3 = Color3.fromRGB(180, 180, 200)
	certPresented.TextScaled = true
	certPresented.Font = Enum.Font.Gotham
	certPresented.ZIndex = 83
	certPresented.Parent = certCard

	-- Avatar puck.
	local certAvatarFrame = Instance.new("Frame")
	certAvatarFrame.AnchorPoint = Vector2.new(0.5, 0)
	certAvatarFrame.Position = UDim2.fromScale(0.18, 0.34)
	certAvatarFrame.Size = UDim2.fromScale(0.16, 0.22)
	certAvatarFrame.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	certAvatarFrame.BorderSizePixel = 0
	certAvatarFrame.ZIndex = 83
	certAvatarFrame.Parent = certCard
	local cafCorner = Instance.new("UICorner")
	cafCorner.CornerRadius = UDim.new(1, 0)
	cafCorner.Parent = certAvatarFrame
	local cafStroke = Instance.new("UIStroke")
	cafStroke.Color = Color3.fromRGB(255, 220, 80)
	cafStroke.Thickness = 3
	cafStroke.Parent = certAvatarFrame

	local certAvatar = Instance.new("ImageLabel")
	certAvatar.AnchorPoint = Vector2.new(0.5, 0.5)
	certAvatar.Position = UDim2.fromScale(0.5, 0.5)
	certAvatar.Size = UDim2.new(1, -8, 1, -8)
	certAvatar.BackgroundTransparency = 1
	certAvatar.Image = ""
	certAvatar.ZIndex = 84
	certAvatar.Parent = certAvatarFrame
	local caCorner = Instance.new("UICorner")
	caCorner.CornerRadius = UDim.new(1, 0)
	caCorner.Parent = certAvatar

	local certName = Instance.new("TextLabel")
	certName.BackgroundTransparency = 1
	certName.AnchorPoint = Vector2.new(0, 0.5)
	certName.Position = UDim2.fromScale(0.36, 0.46)
	certName.Size = UDim2.fromScale(0.6, 0.1)
	certName.TextXAlignment = Enum.TextXAlignment.Left
	certName.Text = ""
	certName.TextColor3 = Color3.fromRGB(255, 255, 255)
	certName.TextScaled = true
	certName.Font = Enum.Font.LuckiestGuy
	certName.TextStrokeTransparency = 0.4
	certName.ZIndex = 83
	certName.Parent = certCard

	local certCitation = Instance.new("TextLabel")
	certCitation.BackgroundTransparency = 1
	certCitation.AnchorPoint = Vector2.new(0, 0)
	certCitation.Position = UDim2.fromScale(0.36, 0.55)
	certCitation.Size = UDim2.fromScale(0.6, 0.06)
	certCitation.TextXAlignment = Enum.TextXAlignment.Left
	certCitation.Text = ""
	certCitation.TextColor3 = Color3.fromRGB(220, 220, 235)
	certCitation.TextScaled = true
	certCitation.TextWrapped = true
	certCitation.Font = Enum.Font.GothamMedium
	certCitation.ZIndex = 83
	certCitation.Parent = certCard

	-- Stats grid: per-map wins.
	local certStats = Instance.new("Frame")
	certStats.BackgroundTransparency = 1
	certStats.Position = UDim2.fromScale(0.08, 0.66)
	certStats.Size = UDim2.fromScale(0.84, 0.16)
	certStats.ZIndex = 83
	certStats.Parent = certCard
	local csLayout = Instance.new("UIListLayout")
	csLayout.FillDirection = Enum.FillDirection.Horizontal
	csLayout.Padding = UDim.new(0, 10)
	csLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	csLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	csLayout.Parent = certStats

	local certFooter = Instance.new("TextLabel")
	certFooter.BackgroundTransparency = 1
	certFooter.Position = UDim2.fromScale(0.05, 0.86)
	certFooter.Size = UDim2.fromScale(0.9, 0.05)
	certFooter.Text = ""
	certFooter.TextColor3 = Color3.fromRGB(180, 180, 200)
	certFooter.TextScaled = true
	certFooter.Font = Enum.Font.Gotham
	certFooter.ZIndex = 83
	certFooter.Parent = certCard

	local certHint = Instance.new("TextLabel")
	certHint.BackgroundTransparency = 1
	certHint.AnchorPoint = Vector2.new(0.5, 1)
	certHint.Position = UDim2.fromScale(0.5, 0.97)
	certHint.Size = UDim2.fromScale(0.6, 0.04)
	certHint.Text = "📸 Press your screenshot key (PrtScn / Shift+Cmd+4) to save"
	certHint.TextColor3 = Color3.fromRGB(180, 180, 200)
	certHint.TextScaled = true
	certHint.Font = Enum.Font.GothamMedium
	certHint.ZIndex = 83
	certHint.Parent = certCard

	local certDismiss = Instance.new("TextButton")
	certDismiss.AnchorPoint = Vector2.new(1, 0)
	certDismiss.Position = UDim2.new(1, -16, 0, 16)
	certDismiss.Size = UDim2.fromOffset(120, 36)
	certDismiss.Text = "DISMISS"
	certDismiss.TextColor3 = Color3.fromRGB(220, 220, 235)
	certDismiss.BackgroundColor3 = Color3.fromRGB(40, 36, 56)
	certDismiss.BorderSizePixel = 0
	certDismiss.Font = Enum.Font.LuckiestGuy
	certDismiss.TextScaled = true
	certDismiss.ZIndex = 85
	certDismiss.Parent = cert
	local cdCorner = Instance.new("UICorner")
	cdCorner.CornerRadius = UDim.new(0, 8)
	cdCorner.Parent = certDismiss
	certDismiss.Activated:Connect(function()
		cert.Visible = false
		self.hubBanner.Visible = true
	end)

	self.certOverlay = cert
	self.certCard = certCard
	self.certStroke = ccStroke
	self.certInnerStroke = ccInnerStroke
	self.certAvatarStroke = cafStroke
	self.certTitle = certTitle
	self.certName = certName
	self.certCitation = certCitation
	self.certAvatar = certAvatar
	self.certStats = certStats
	self.certFooter = certFooter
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

	Remotes.event("ChampionScreen").OnClientEvent:Connect(function(payload)
		-- Server fires this just before MatchEnd dismiss; queue it so the cert
		-- replaces the hub-return rather than racing the results overlay.
		self._pendingCert = payload
	end)

	Remotes.event("TowerLevelUp").OnClientEvent:Connect(function(payload)
		self:_onTowerLevelUp(payload)
	end)

	Remotes.event("NotificationEngage").OnClientEvent:Connect(function(payload)
		if not self.notifPrompt then
			return
		end
		self.notifText.Text = "🔔 " .. ((payload and payload.text) or "NOTIFICATION")
		self.notifPrompt.Visible = true
	end)

	Remotes.event("PromptShow").OnClientEvent:Connect(function(payload)
		self:_onPromptShow(payload)
	end)

	Remotes.event("PromptResolve").OnClientEvent:Connect(function(payload)
		self:_onPromptResolve(payload)
	end)

	Remotes.event("PromptHint").OnClientEvent:Connect(function(payload)
		self:_onPromptHint(payload)
	end)

	Remotes.event("ReassureFx").OnClientEvent:Connect(function(payload)
		self:_onReassureFx(payload)
	end)

	-- Per-player local state: track reassure cooldown for the action prompt UI.
	self._lastReassureAt = 0
	self._reassureCooldown = 8

	-- Proximity tick — drives the action prompt UI (no server roundtrip needed,
	-- the server enforces the same checks when the key is actually pressed).
	RunService.Heartbeat:Connect(function()
		self:_updateActionPrompt()
	end)

	-- Keyboard. 1/2/3/4 = answer options. Y accepts intro. E reassures FRIEND.
	-- F waves over the nearest available bystander.
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then
			return
		end
		local key = input.KeyCode
		if self._currentPromptId and not self._currentPromptResolved then
			if key == Enum.KeyCode.One then
				self:_handlePromptKey(1)
				return
			elseif key == Enum.KeyCode.Two then
				self:_handlePromptKey(2)
				return
			elseif key == Enum.KeyCode.Three then
				self:_handlePromptKey(3)
				return
			elseif key == Enum.KeyCode.Four then
				self:_handlePromptKey(4)
				return
			elseif key == Enum.KeyCode.Y and self._currentPromptIsIntro then
				self:_handlePromptKey(1)
				return
			end
		end
		-- Reassure / wave bystander work outside the prompt too — players
		-- should be moving around between encounters.
		if key == Enum.KeyCode.E then
			-- Tower NOTIFICATIONS prompt takes priority over reassure when
			-- visible — pressing E here dismisses the active notification.
			if self.notifPrompt and self.notifPrompt.Visible then
				Remotes.event("NotificationDismiss"):FireServer()
				self.notifPrompt.Visible = false
				return
			end
			self:_tryReassure()
		elseif key == Enum.KeyCode.F then
			self:_tryWave()
		end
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
	-- Queues are gone — entry is now ProximityPrompt-driven. Plaque just
	-- nudges the player to press E. Iterates the payload only to enumerate
	-- the known map plaques.
	if typeof(payload) ~= "table" then
		return
	end
	for _, entry in payload do
		local label = findPlaque(entry.mapId)
		if label then
			label.Text = "PRESS [E] TO ENTER"
		end
	end
end

-- Per-map tutorial body for the pre-match countdown screen. Server fires
-- MatchStart with QUEUE_COUNTDOWN_SECONDS in the future; the title card
-- shows for that whole window so every player gets to read this before GO.
local MATCH_TUTORIALS: { [string]: string } = {
	[Maps.TOWER] = "Climb the tower. Get to the top floor and hold the green TOUCH GRASS pad for 10 seconds straight.\n\n• [WASD] move · [Space] jump\n• Avoid SHORTS, banners, falling-meme hazards\n• First to grass wins.",
	[Maps.BLOCK_PARTY] = "Co-op. A FRIEND is being piled on online. Vote together — kindly — on every pile-on.\n\n• Each prompt has 4 options. Pick the kind / honest one.\n• [E] near the FRIEND to reassure · [F] near a bystander to wave\n• Most correct group votes wins.",
	[Maps.FEED] = "2-team paint territory. Cover more tiles than the other team before the timer hits zero.\n\n• [LMB / THROW] paint a tile · [Q / SLIDE] dash burst · [Shift / SPRINT] held = run\n• TRUTH paint sticks. HYPE paint splashes 5 tiles + fades in 25s.\n• Most tiles at time = win.",
}

function MatchController:_onMatchStart(payload)
	self._currentMapId = payload.mapId
	self._matchEndsAt = payload.endsAt or 0

	-- Hide hub banner during match.
	self.hubBanner.Visible = false

	-- Title card sequence.
	self.titleOverlay.Visible = true
	self.titleOverlay.BackgroundTransparency = 0.05
	self.titleText.Text = payload.title or "MATCH"
	local meta = Maps.META[payload.mapId]
	self.titleText.TextColor3 = (meta and meta.color) or Color3.fromRGB(255, 255, 255)
	self.titleText.TextTransparency = 0
	self.subtitleText.Text = payload.subtitle or ""
	self.subtitleText.TextTransparency = 0
	self.themeText.Text = "THEME · " .. (payload.theme or "")
	self.themeText.TextTransparency = 0

	-- Tutorial card. Tinted by map color so each game's pre-match read feels
	-- distinct (TOWER green, BP pink, FEED cyan).
	local tutorialBody = MATCH_TUTORIALS[payload.mapId] or "Get ready. Match starting."
	self.tutorialFrame.Visible = true
	self.tutorialFrame.BackgroundTransparency = 0.1
	local tfStroke = self.tutorialFrame:FindFirstChildOfClass("UIStroke")
	if tfStroke then
		tfStroke.Color = (meta and meta.color) or Color3.fromRGB(255, 220, 80)
		-- Reset stroke transparency in case the previous match faded it out.
		tfStroke.Transparency = 0
	end
	self.tutorialHeader.Text = string.format("%s · OBJECTIVE", payload.title or "MATCH")
	self.tutorialHeader.TextColor3 = (meta and meta.color) or Color3.fromRGB(255, 220, 80)
	self.tutorialHeader.TextTransparency = 0
	self.tutorialBody.Text = tutorialBody
	self.tutorialBody.TextTransparency = 0

	-- Animated countdown if startingAt is in the future.
	local secondsToGo = math.max(0, math.floor((payload.startingAt or os.time()) - os.time()))
	for i = secondsToGo, 1, -1 do
		self.countdownText.Text = tostring(i)
		self.countdownText.TextTransparency = 0
		self.countdownText.Size = UDim2.fromScale(0.3, 0.18)
		TweenService:Create(
			self.countdownText,
			TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(0.22, 0.14), TextTransparency = 1 }
		):Play()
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
	TweenService:Create(self.tutorialFrame, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	TweenService:Create(self.tutorialHeader, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	TweenService:Create(self.tutorialBody, TweenInfo.new(0.35), { TextTransparency = 1 }):Play()
	if self.tutorialFrame:FindFirstChildOfClass("UIStroke") then
		TweenService:Create(
			self.tutorialFrame:FindFirstChildOfClass("UIStroke"),
			TweenInfo.new(0.35),
			{ Transparency = 1 }
		):Play()
	end
	task.wait(0.4)
	self.titleOverlay.Visible = false
	self.tutorialFrame.Visible = false
	self.titleText.TextTransparency = 0
	self.subtitleText.TextTransparency = 0
	self.themeText.TextTransparency = 0

	-- Activate live HUD + per-mode offense controllers. Feed uses paint
	-- throw + slide instead of the universal Splat Gun, so we flip those
	-- two on/off based on which map opened.
	self.matchHUD.Visible = true
	if self._currentMapId == Maps.FEED then
		self._weapon:setEnabled(false)
		if self._paint then
			self._paint:setEnabled(true)
		end
	else
		self._weapon:setEnabled(true)
		if self._paint then
			self._paint:setEnabled(false)
		end
	end
	self._hud:setInMatch(true)

	-- Reset Tower BREATHE meter so a new match doesn't show the previous
	-- match's progress until the first MatchUpdate lands.
	if self.padFill then
		self.padFill.Size = UDim2.fromScale(0, 1)
	end
	if self.padTime then
		self.padTime.Text = "0.0 / 10s"
	end
	if self.padLabel then
		self.padLabel.Text = "🌱  BREATHE"
	end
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

	-- Per-map HUD swap.
	local mapId = payload.mapId
	self.bpHUD.Visible = mapId == Maps.BLOCK_PARTY
	self.feedHUD.Visible = mapId == Maps.FEED
	self.padFill.Parent.Visible = mapId == Maps.TOWER

	-- Block Party HUD updates (FRIEND HP + confidence + waypoint progress).
	if mapId == Maps.BLOCK_PARTY then
		local hp = state.friendHealth or 0
		local maxHp = state.friendMaxHealth or 1
		self.friendHpFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
		self.friendHpLabel.Text = string.format("FRIEND %d/%d", math.floor(hp), math.floor(maxHp))
		self.friendHpFill.BackgroundColor3 = Color3.fromRGB(255, 130, 200)

		local conf = state.friendConfidence or 0
		local maxConf = state.friendMaxConfidence or 100
		local confPct = math.clamp(conf / maxConf, 0, 1)
		self.confidenceFill.Size = UDim2.fromScale(confPct, 1)
		self.confidenceLabel.Text = string.format("CONFIDENCE %d%%", math.floor(confPct * 100))
		-- Color shifts blue (calm) → orange (shaky) → red (panicking).
		local confColor
		if confPct > 0.5 then
			confColor = Color3.fromRGB(120, 230, 255)
		elseif confPct > 0.25 then
			confColor = Color3.fromRGB(255, 180, 80)
		else
			confColor = Color3.fromRGB(255, 90, 100)
		end
		self.confidenceFill.BackgroundColor3 = confColor

		self.bpProgressLabel.Text = string.format(
			"%d/%d  ·  %d BULLIES",
			state.waypointIdx or 0,
			state.waypointTotal or 0,
			state.bulliesRemaining or 0
		)

		-- Cache bystander caps for the action prompt UI.
		self._bystandersInvited = state.bystandersInvited or 0
		self._bystandersMax = state.bystandersMax or 5

		-- Live combo badge update — bullies joining the active encounter pop the count.
		if self._currentPromptId and not self._currentPromptResolved and not self._currentPromptIsIntro then
			local liveCount = state.promptComboCount or 0
			if liveCount ~= self._lastComboCount then
				self._lastComboCount = liveCount
				self:_updateComboBadge(liveCount)
			end
			-- Refresh the "WAITING · N/M VOTED" header for the local player
			-- once they've locked their answer. (Pre-vote we leave the
			-- standard "press [1][2][3][4]" prompt up.)
			if self._currentPromptVoted then
				local votesIn = state.promptVotesIn or 0
				local votesTotal = state.promptVotesTotal or 0
				if votesTotal > 1 then
					self.promptHeader.Text = string.format("VOTE LOCKED · %d/%d VOTED", votesIn, votesTotal)
				end
			end
		end
	end

	-- Feed HUD updates (team paint percentages).
	if mapId == Maps.FEED then
		local total = math.max(1, state.total or 1)
		local truthPct = (state.truth or 0) / total
		local hypePct = (state.hype or 0) / total
		self.feedTruthFill.Size = UDim2.fromScale(math.clamp(truthPct, 0, 1), 1)
		self.feedHypeFill.Size = UDim2.fromScale(math.clamp(hypePct, 0, 1), 1)
		self.feedTruthLabel.Text = string.format("TRUTH %d%%", math.floor(truthPct * 100))
		self.feedHypeLabel.Text = string.format("%d%% HYPE", math.floor(hypePct * 100))
	end

	-- Pad fill (Tower-specific but harmless when state.leaderboard is missing).
	local leaderboard = state.leaderboard
	local target = state.padHoldTarget or 10
	if leaderboard then
		-- Tower rows have .time, Block Party rows have .score. Pick whichever
		-- the row carries and use it as the sort key.
		local function rowValue(entry)
			return entry.score or entry.time or 0
		end

		-- Find local player in leaderboard (drives the Tower BREATHE meter).
		for _, row in leaderboard do
			if row.name == localPlayer.Name and row.time then
				local pct = math.clamp(row.time / target, 0, 1)
				self.padFill.Size = UDim2.fromScale(pct, 1)
				if self.padTime then
					self.padTime.Text = string.format("%.1f / %ds", row.time, target)
				end
				if self.padLabel then
					-- Affirmation cycles with hold percentage so the lesson
					-- (you have to actually stay off-screen long enough to
					-- feel it) reads out loud as the meter fills.
					local affirmation
					if pct >= 1 then
						affirmation = "🌳  TOUCHED GRASS!"
					elseif pct >= 0.75 then
						affirmation = "🌱  ALMOST THERE"
					elseif pct >= 0.55 then
						affirmation = "🌿  YOU'RE DOING GREAT"
					elseif pct >= 0.35 then
						affirmation = "🌬️  STAY WITH IT"
					elseif pct > 0.001 then
						affirmation = "🍃  KEEP HOLDING"
					else
						affirmation = "🌱  BREATHE"
					end
					self.padLabel.Text = affirmation
				end
				break
			end
		end

		table.sort(leaderboard, function(a, b)
			return rowValue(a) > rowValue(b)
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
			local label
			if entry.score then
				label = string.format("%d. %s — %d", i, entry.name, entry.score)
			elseif entry.time then
				label = string.format("%d. %s — %.1fs", i, entry.name, entry.time)
			else
				label = string.format("%d. %s", i, entry.name)
			end
			local row = Instance.new("TextLabel")
			row.BackgroundTransparency = 1
			row.Size = UDim2.new(1, 0, 0, 22)
			row.Text = label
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

local KEY_COLORS = {
	Color3.fromRGB(255, 90, 110),
	Color3.fromRGB(80, 200, 255),
	Color3.fromRGB(255, 220, 80),
	Color3.fromRGB(180, 130, 255),
}

local KEY_NAMES = { "1", "2", "3", "4" }
local KEY_CODES = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
}

function MatchController:_onPromptShow(payload)
	self._currentPromptId = payload.id
	self._currentPromptIsIntro = payload.intro == true
	self._currentPromptResolved = false
	-- Per-player voting: until you press a key your vote is not in. After it
	-- locks the header switches to "WAITING FOR OTHERS · X/Y VOTED" so you
	-- know the encounter is gated on the rest of the team.
	self._currentPromptVoted = false

	-- Hint banner resets per-prompt — bystanders can each contribute a hint
	-- and the count accumulates across them.
	self.hintBanner.Visible = false
	self.hintLabel.Text = ""
	self._hintEliminated = {} :: { [number]: boolean }
	self._hintCount = 0

	-- Build option cards.
	for _, child in self.promptOptionsContainer:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	self.promptOptionFrames = {}

	if payload.intro then
		self.promptHeader.Text = "FRIEND SAYS · PRESS [Y] OR [1] TO ACCEPT"
		self.promptHeader.TextColor3 = Color3.fromRGB(255, 130, 200)
	else
		self.promptHeader.Text = "BULLY BLOCKING THE WAY · PRESS [1] [2] [3] [4]"
		self.promptHeader.TextColor3 = Color3.fromRGB(255, 220, 80)
	end

	-- Combo badge initial state.
	local initialCombo = payload.comboCount or (payload.intro and 0 or 1)
	self._lastComboCount = initialCombo
	self:_updateComboBadge(initialCombo)

	-- Timer setup. Use os.clock for precision; the server's endsAt comes in
	-- os.time seconds, so convert against the local clock at receive time.
	local now = os.clock()
	local secondsLeft = math.max(1, (payload.endsAt or os.time()) - os.time())
	self._currentPromptStartedAt = now
	self._currentPromptDuration = secondsLeft
	self.promptTimerFill.Size = UDim2.fromScale(1, 1)
	self.promptTimerFill.BackgroundColor3 = Color3.fromRGB(80, 230, 120)
	self.promptTimerLabel.Text = string.format("%ds", math.ceil(secondsLeft))

	if self._timerConn then
		self._timerConn:Disconnect()
		self._timerConn = nil
	end
	self._timerConn = RunService.Heartbeat:Connect(function()
		if not self._currentPromptId or self._currentPromptResolved then
			return
		end
		local elapsed = os.clock() - self._currentPromptStartedAt
		local remaining = math.max(0, self._currentPromptDuration - elapsed)
		local pct = math.clamp(remaining / self._currentPromptDuration, 0, 1)
		self.promptTimerFill.Size = UDim2.fromScale(pct, 1)
		-- Color lerp green → yellow → red.
		local color
		if pct > 0.5 then
			local t = (pct - 0.5) * 2
			color = Color3.fromRGB(255, 220, 80):Lerp(Color3.fromRGB(80, 230, 120), t)
		else
			local t = pct * 2
			color = Color3.fromRGB(230, 60, 70):Lerp(Color3.fromRGB(255, 220, 80), t)
		end
		self.promptTimerFill.BackgroundColor3 = color
		self.promptTimerLabel.Text = string.format("%ds", math.ceil(remaining))
	end)

	self.promptQuestion.Text = payload.question or ""

	local options = payload.options or {}
	for i = 1, math.max(#options, 1) do
		local option = options[i]
		if not option then
			break
		end
		local card = Instance.new("Frame")
		card.BackgroundColor3 = KEY_COLORS[i] or Color3.fromRGB(220, 220, 235)
		card.BorderSizePixel = 0
		card.LayoutOrder = i
		card.ZIndex = 16
		card.Parent = self.promptOptionsContainer
		local cc = Instance.new("UICorner")
		cc.CornerRadius = UDim.new(0, 8)
		cc.Parent = card
		local cs = Instance.new("UIStroke")
		cs.Color = Color3.fromRGB(20, 18, 32)
		cs.Thickness = 2
		cs.Parent = card

		local key = Instance.new("TextLabel")
		key.AnchorPoint = Vector2.new(0, 0.5)
		key.BackgroundTransparency = 1
		key.Position = UDim2.fromScale(0.04, 0.5)
		key.Size = UDim2.fromScale(0.16, 0.85)
		key.Text = "[" .. (KEY_NAMES[i] or tostring(i)) .. "]"
		key.TextColor3 = Color3.fromRGB(20, 18, 32)
		key.TextScaled = true
		key.Font = Enum.Font.LuckiestGuy
		key.ZIndex = 17
		key.Parent = card

		local text = Instance.new("TextLabel")
		text.AnchorPoint = Vector2.new(1, 0.5)
		text.BackgroundTransparency = 1
		text.Position = UDim2.fromScale(0.98, 0.5)
		text.Size = UDim2.fromScale(0.78, 0.85)
		text.Text = option.text or "—"
		text.TextColor3 = Color3.fromRGB(20, 18, 32)
		text.TextScaled = true
		text.TextWrapped = true
		text.Font = Enum.Font.GothamBold
		text.TextXAlignment = Enum.TextXAlignment.Left
		text.ZIndex = 17
		text.Parent = card

		table.insert(self.promptOptionFrames, card)
	end

	self.promptFrame.Visible = true
	self.promptFrame.BackgroundTransparency = 1
	TweenService:Create(self.promptFrame, TweenInfo.new(0.25), { BackgroundTransparency = 0.05 }):Play()
end

function MatchController:_updateComboBadge(count: number)
	if not self.comboBadge then
		return
	end
	if count and count >= 2 then
		self.comboBadge.Visible = true
		self.comboLabel.Text = string.format("x%d COMBO", count)
		-- Punchy pop on increment, then settle.
		self.comboBadge.Size = UDim2.fromScale(0.16, 0.075)
		TweenService:Create(
			self.comboBadge,
			TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(0.13, 0.06) }
		):Play()
		-- Auto-hide ~2s after the most recent update. Token check makes sure
		-- a stale timer doesn't hide the badge when a fresh increment came in.
		self._comboHideToken = (self._comboHideToken or 0) + 1
		local myToken = self._comboHideToken
		task.delay(2.0, function()
			if self._comboHideToken == myToken and self.comboBadge then
				self.comboBadge.Visible = false
			end
		end)
	else
		self.comboBadge.Visible = false
	end
end

local SCORE_POP_PHRASES = {
	[1] = "GOOD!",
	[2] = "NICE!",
	[3] = "GREAT!",
	[4] = "HUGE!",
}
local SCORE_POP_PHRASE_BIG = "MASSIVE!"

function MatchController:_playScorePop(points: number, comboCount: number)
	local pop = self.scorePop
	if not pop then
		return
	end
	local phrase
	if comboCount >= 5 then
		phrase = SCORE_POP_PHRASE_BIG
	else
		phrase = SCORE_POP_PHRASES[math.max(1, comboCount)] or "GOOD!"
	end
	if comboCount >= 2 then
		pop.Text = string.format("x%d  ·  +%d POINTS  ·  %s", comboCount, points, phrase)
	else
		pop.Text = string.format("+%d POINTS  ·  %s", points, phrase)
	end
	pop.Visible = true
	-- Reset to start state, then animate up + fade. Left-anchored so the
	-- pop drifts upward in the same column.
	pop.Position = UDim2.fromScale(0.04, 0.71)
	pop.Size = UDim2.fromScale(0.4, 0.1)
	pop.TextTransparency = 0
	pop.TextStrokeTransparency = 0
	TweenService:Create(
		pop,
		TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = UDim2.fromScale(0.32, 0.08) }
	):Play()
	-- Slower float + later fade — the pop now lingers ~1s longer than before.
	TweenService:Create(
		pop,
		TweenInfo.new(2.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = UDim2.fromScale(0.04, 0.55), TextTransparency = 1, TextStrokeTransparency = 1 }
	):Play()
	task.delay(2.5, function()
		if pop then
			pop.Visible = false
		end
	end)
end

-- ============================================================================
-- PER-PLAYER RESOLVE ANIMATIONS
-- ----------------------------------------------------------------------------
-- Server hands each client the bullies + friend refs and the client locally
-- tweens them based on personal vote. Local writes to a server-owned BasePart
-- don't replicate, so each player sees their own outcome on the same shared
-- models. Server destroys the bullies after a delay so they go away cleanly.
-- ============================================================================

local function clientPivotIfAlive(model: Model, cf: CFrame)
	if model and model.Parent and model.PrimaryPart then
		model:PivotTo(cf)
	end
end

-- Fades a bully's parts to transparent locally. Local writes to server-owned
-- BasePart Transparency don't replicate, so each player's view fades on its
-- own. Hides any momentary CFrame snap-back if Roblox decides to re-broadcast
-- the bully's authoritative position before the server destroys it.
local function fadeBullyOut(bully: Model)
	if not bully then
		return
	end
	for _, descendant in bully:GetDescendants() do
		if descendant:IsA("BasePart") then
			TweenService:Create(descendant, TweenInfo.new(0.4, Enum.EasingStyle.Quad), { Transparency = 1 })
				:Play()
		elseif descendant:IsA("Decal") then
			TweenService:Create(descendant, TweenInfo.new(0.4, Enum.EasingStyle.Quad), { Transparency = 1 })
				:Play()
		elseif descendant:IsA("BillboardGui") then
			descendant.Enabled = false
		end
	end
end

local function clientToppleBully(bully: Model)
	if not bully or not bully.PrimaryPart then
		return
	end
	local startCF = bully.PrimaryPart.CFrame
	local fellCF = startCF * CFrame.Angles(0, 0, math.rad(-90)) - startCF.UpVector * 1.5
	local progress = Instance.new("NumberValue")
	progress.Value = 0
	local conn
	conn = progress.Changed:Connect(function(v)
		clientPivotIfAlive(bully, startCF:Lerp(fellCF, v))
	end)
	local tween = TweenService:Create(
		progress,
		TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.In),
		{ Value = 1 }
	)
	tween:Play()
	tween.Completed:Once(function()
		conn:Disconnect()
		progress:Destroy()
		fadeBullyOut(bully)
	end)
end

local function clientLungeBully(bully: Model, friendPos: Vector3)
	if not bully or not bully.PrimaryPart then
		return
	end
	local startCF = bully.PrimaryPart.CFrame
	local toFriend = friendPos - startCF.Position
	local flat = Vector3.new(toFriend.X, 0, toFriend.Z)
	local dir = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, 1)
	local lungeCF = startCF + dir * 4 + Vector3.new(0, 0.4, 0)
	local progress = Instance.new("NumberValue")
	progress.Value = 0
	local conn
	conn = progress.Changed:Connect(function(v)
		clientPivotIfAlive(bully, startCF:Lerp(lungeCF, v))
	end)
	local tween = TweenService:Create(
		progress,
		TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Value = 1 }
	)
	tween:Play()
	tween.Completed:Once(function()
		conn:Disconnect()
		progress:Destroy()
		fadeBullyOut(bully)
	end)
end

-- Stagger out, hold, then RECOVER smoothly back to the original position.
-- Recovering matters: server resumes Walk from its authoritative (original)
-- position once POST_RESOLVE_PAUSE elapses, so leaving FRIEND locally
-- displaced would cause a 4-stud snap forward when the server takes over.
local function clientFriendStagger(friend: Model)
	if not friend or not friend.PrimaryPart then
		return
	end
	local startCF = friend.PrimaryPart.CFrame
	local backCF = startCF - startCF.LookVector * 4
	local stumbleCF = backCF * CFrame.Angles(math.rad(-15), 0, 0)

	local outProgress = Instance.new("NumberValue")
	outProgress.Value = 0
	local outConn = outProgress.Changed:Connect(function(v)
		clientPivotIfAlive(friend, startCF:Lerp(stumbleCF, v))
	end)
	local outTween = TweenService:Create(
		outProgress,
		TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Value = 1 }
	)
	outTween:Play()
	outTween.Completed:Once(function()
		outConn:Disconnect()
		outProgress:Destroy()
		task.wait(0.15)
		if not (friend and friend.Parent and friend.PrimaryPart) then
			return
		end
		-- Tween back to the server's authoritative position so the handoff
		-- when phase=Walk resumes is seamless.
		local recoverProgress = Instance.new("NumberValue")
		recoverProgress.Value = 0
		local recoverConn = recoverProgress.Changed:Connect(function(v)
			clientPivotIfAlive(friend, stumbleCF:Lerp(startCF, v))
		end)
		local recoverTween = TweenService:Create(
			recoverProgress,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ Value = 1 }
		)
		recoverTween:Play()
		recoverTween.Completed:Once(function()
			recoverConn:Disconnect()
			recoverProgress:Destroy()
		end)
	end)
end

function MatchController:_playResolveAnimations(bullies: { Model }, friend: Model?, wasGood: boolean)
	local friendPos = friend and friend.PrimaryPart and friend.PrimaryPart.Position or Vector3.new()
	for _, bully in bullies do
		if wasGood then
			clientToppleBully(bully)
		else
			clientLungeBully(bully, friendPos)
		end
	end
	if (not wasGood) and friend then
		-- Stagger only fires for the local player whose vote was wrong; right
		-- voters see FRIEND continue unfazed.
		clientFriendStagger(friend)
	end
end

function MatchController:_screenFlash(wasGood: boolean)
	if not self.screenFlash then
		return
	end
	local color = wasGood and Color3.fromRGB(120, 230, 150) or Color3.fromRGB(230, 80, 90)
	self.screenFlash.BackgroundColor3 = color
	self.screenFlash.BackgroundTransparency = 0.65
	TweenService
		:Create(self.screenFlash, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		})
		:Play()
end

function MatchController:_onPromptResolve(payload)
	self._currentPromptResolved = true
	if self._timerConn then
		self._timerConn:Disconnect()
		self._timerConn = nil
	end
	-- Slam timer to its final color/state.
	if payload.wasGood then
		self.promptTimerFill.BackgroundColor3 = Color3.fromRGB(80, 230, 120)
	else
		self.promptTimerFill.BackgroundColor3 = Color3.fromRGB(230, 60, 70)
	end

	-- Per-player resolve animations: only fires for live encounters (server
	-- skips topple/pushFriendBack and hands the model refs to each client).
	if not payload.intro and payload.bullies then
		self:_playResolveAnimations(payload.bullies, payload.friend, payload.wasGood == true)
		self:_screenFlash(payload.wasGood == true)
	end

	local winningIdx = payload.winningIndex
	for i, card in self.promptOptionFrames do
		if i == winningIdx then
			card.BackgroundColor3 = payload.wasGood and Color3.fromRGB(80, 230, 120)
				or Color3.fromRGB(230, 60, 80)
		else
			card.BackgroundColor3 = card.BackgroundColor3:Lerp(Color3.fromRGB(60, 60, 80), 0.6)
		end
	end

	local count = payload.comboCount or 0
	-- worldGood / voteSummary only present in multiplayer encounters; in solo
	-- they're nil and we fall through to the personal-only branches.
	local worldGood = payload.worldGood
	if payload.intro then
		self.promptHeader.Text = "LET'S GO · ESCORT FRIEND HOME"
		self.promptHeader.TextColor3 = Color3.fromRGB(80, 230, 120)
	elseif payload.wasGood then
		if worldGood == false then
			-- You got it right but the team's votes broke wrong.
			self.promptHeader.Text =
				string.format("GOOD CALL · TEAM SLIPPED · +%d", payload.pointsAwarded or 0)
		elseif count >= 2 then
			self.promptHeader.Text = string.format("x%d COMBO! +%d", count, payload.pointsAwarded or 0)
		else
			self.promptHeader.Text = string.format("GOOD CALL · +%d", payload.pointsAwarded or 0)
		end
		self.promptHeader.TextColor3 = Color3.fromRGB(80, 230, 120)
		-- Big floating "+N · NICE!" feedback so the score increment registers.
		self:_playScorePop(payload.pointsAwarded or 0, count)
	else
		if worldGood == true then
			-- Your vote was wrong but the team carried.
			self.promptHeader.Text = "BAD CALL · TEAM CARRIED YOU"
		elseif count >= 2 then
			self.promptHeader.Text = string.format("BAD CALL · %d BULLIES HIT FRIEND", count)
		else
			self.promptHeader.Text = "BAD CALL · FRIEND TOOK THE HIT"
		end
		self.promptHeader.TextColor3 = Color3.fromRGB(230, 80, 80)
	end

	-- Keep the combo badge visible during the resolve hold for the celebration.
	if count >= 2 then
		self.comboBadge.Visible = true
		self.comboLabel.Text = string.format("x%d!", count)
		self.comboBadge.BackgroundColor3 = payload.wasGood and Color3.fromRGB(80, 230, 120)
			or Color3.fromRGB(230, 60, 80)
	else
		self.comboBadge.Visible = false
	end

	task.delay(2.0, function()
		TweenService:Create(self.promptFrame, TweenInfo.new(0.25), { BackgroundTransparency = 1 }):Play()
		task.delay(0.3, function()
			self.promptFrame.Visible = false
			self.comboBadge.Visible = false
			self.comboBadge.BackgroundColor3 = Color3.fromRGB(255, 90, 110)
		end)
	end)
end

function MatchController:_handlePromptKey(idx: number)
	if not self._currentPromptId or self._currentPromptResolved then
		return
	end
	if self._currentPromptVoted then
		return -- vote locked; no changing answers
	end
	local optionCount = #self.promptOptionFrames
	if idx > optionCount then
		return
	end
	-- Visual lock-in.
	for i, card in self.promptOptionFrames do
		if i == idx then
			card.BackgroundColor3 = (KEY_COLORS[i] or Color3.fromRGB(220, 220, 235)):Lerp(
				Color3.fromRGB(255, 255, 255),
				0.4
			)
		else
			card.BackgroundColor3 = (KEY_COLORS[i] or Color3.fromRGB(220, 220, 235)):Lerp(
				Color3.fromRGB(60, 60, 80),
				0.5
			)
		end
	end
	self._currentPromptVoted = true
	-- Switch header to a waiting state until everyone else weighs in. The
	-- live count comes from MatchUpdate broadcasts (promptVotesIn/Total).
	if not self._currentPromptIsIntro then
		self.promptHeader.Text = "VOTE LOCKED · WAITING FOR OTHERS"
		self.promptHeader.TextColor3 = Color3.fromRGB(180, 200, 255)
	end
	Remotes.event("PromptVote"):FireServer(self._currentPromptId, idx)
end

-- ============================================================================
-- BLOCK PARTY: proximity action prompt + reassure/wave + bystander hints
-- ============================================================================

local PROXIMITY_RADIUS = 14 -- mirrors server REASSURE_RANGE
local WAVE_RADIUS = 9 -- mirrors server BYSTANDER_WAVE_RADIUS

local function findBPMap(): Folder?
	local mapsFolder = Workspace:FindFirstChild("Maps")
	local bpMap = mapsFolder and mapsFolder:FindFirstChild("BlockPartyMap")
	return bpMap :: Folder?
end

local function findNearestFriendAndBystander(pos: Vector3): (Model?, number, Model?, number)
	local bpMap = findBPMap()
	if not bpMap then
		return nil, math.huge, nil, math.huge
	end
	local friend, friendDist = nil :: Model?, math.huge
	local bystander, bystanderDist = nil :: Model?, math.huge
	for _, model in bpMap:GetChildren() do
		if not model:IsA("Model") or not model.PrimaryPart then
			continue
		end
		local tag = model:GetAttribute("CharacterTag")
		if tag == "Friend" then
			local d = (model.PrimaryPart.Position - pos).Magnitude
			if d < friendDist then
				friend = model
				friendDist = d
			end
		elseif tag == "Bystander" and model:GetAttribute("Available") then
			local d = (model.PrimaryPart.Position - pos).Magnitude
			if d < bystanderDist then
				bystander = model
				bystanderDist = d
			end
		end
	end
	return friend, friendDist, bystander, bystanderDist
end

function MatchController:_updateActionPrompt()
	if self._currentMapId ~= Maps.BLOCK_PARTY then
		if self.actionPrompt and self.actionPrompt.Visible then
			self.actionPrompt.Visible = false
		end
		return
	end
	local char = localPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		self.actionPrompt.Visible = false
		return
	end
	local _, friendDist, _, bystanderDist = findNearestFriendAndBystander(hrp.Position)
	local now = os.clock()
	local cdRemaining = math.max(0, self._reassureCooldown - (now - self._lastReassureAt))
	local cdPct = (self._reassureCooldown > 0) and math.clamp(1 - cdRemaining / self._reassureCooldown, 0, 1)
		or 1

	local invited = self._bystandersInvited or 0
	local maxInvites = self._bystandersMax or 5
	local capReached = invited >= maxInvites

	if friendDist <= PROXIMITY_RADIUS then
		self.actionPrompt.Visible = true
		if cdRemaining > 0 then
			self.actionLabel.Text = string.format("REASSURE  %.1fs", cdRemaining)
			self.actionLabel.TextColor3 = Color3.fromRGB(180, 180, 200)
			self.actionCooldownFill.BackgroundColor3 = Color3.fromRGB(160, 100, 140)
		else
			self.actionLabel.Text = "[E] REASSURE"
			self.actionLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
			self.actionCooldownFill.BackgroundColor3 = Color3.fromRGB(255, 130, 200)
		end
		self.actionCooldownFill.Size = UDim2.fromScale(cdPct, 1)
	elseif bystanderDist <= WAVE_RADIUS and not capReached then
		self.actionPrompt.Visible = true
		self.actionLabel.Text = string.format("[F] WAVE OVER  (%d/%d)", invited, maxInvites)
		self.actionLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
		self.actionCooldownFill.Size = UDim2.fromScale(1, 1)
		self.actionCooldownFill.BackgroundColor3 = Color3.fromRGB(255, 220, 80)
	else
		self.actionPrompt.Visible = false
	end
end

function MatchController:_tryReassure()
	if self._currentMapId ~= Maps.BLOCK_PARTY then
		return
	end
	local now = os.clock()
	if now - self._lastReassureAt < self._reassureCooldown then
		return
	end
	local char = localPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local _, friendDist = findNearestFriendAndBystander(hrp.Position)
	if friendDist > PROXIMITY_RADIUS then
		return
	end
	self._lastReassureAt = now -- start the cooldown immediately for snappy UI
	Remotes.event("Reassure"):FireServer()
end

function MatchController:_tryWave()
	if self._currentMapId ~= Maps.BLOCK_PARTY then
		return
	end
	-- Server validates proximity + availability; just fire.
	Remotes.event("WaveBystander"):FireServer()
end

function MatchController:_onPromptHint(payload)
	if not payload or not self._currentPromptId then
		return
	end
	if payload.id ~= self._currentPromptId then
		return
	end
	if not self._hintEliminated then
		self._hintEliminated = {}
	end
	if payload.eliminatedIndex then
		self._hintEliminated[payload.eliminatedIndex] = true
	end
	self._hintCount = payload.bystanderCount or ((self._hintCount or 0) + 1)

	-- Dim each eliminated option card; leaves the kept ones at full color.
	for i, card in self.promptOptionFrames do
		if self._hintEliminated[i] then
			card.BackgroundColor3 = card.BackgroundColor3:Lerp(Color3.fromRGB(60, 60, 80), 0.75)
			for _, child in card:GetChildren() do
				if child:IsA("TextLabel") then
					child.TextTransparency = 0.55
				end
			end
		end
	end

	local count = self._hintCount or 0
	local plural = (count == 1) and "BYSTANDER" or "BYSTANDERS"
	self.hintLabel.Text = string.format(
		"%d %s WEIGHED IN — %d OPTION%s LEFT",
		count,
		plural,
		math.max(0, #self.promptOptionFrames - count),
		(#self.promptOptionFrames - count == 1) and "" or "S"
	)
	self.hintBanner.Visible = true
end

function MatchController:_onReassureFx(_payload)
	-- Brief flash on the confidence bar so the team sees the moment register.
	if not self.confidenceFill then
		return
	end
	local prev = self.confidenceFill.BackgroundColor3
	self.confidenceFill.BackgroundColor3 = Color3.fromRGB(255, 230, 245)
	task.delay(0.2, function()
		if self.confidenceFill then
			self.confidenceFill.BackgroundColor3 = prev
		end
	end)
end

function MatchController:_onTowerLevelUp(payload)
	if not self.levelUpToast then
		return
	end
	local headline = payload and payload.message or "GOOD JOB!"
	local points = payload and payload.points or 0
	self.levelUpHeadline.Text = headline
	self.levelUpPoints.Text = string.format("+%d POINTS", points)

	-- Pop in with a brief scale animation, hold ~3s, hide. Token guards
	-- against rapid re-fires so a second toast cancels the first cleanly.
	self._levelUpToken = (self._levelUpToken or 0) + 1
	local token = self._levelUpToken
	self.levelUpToast.Visible = true
	local targetSize = UDim2.fromScale(0.55, 0.18)
	self.levelUpToast.Size = UDim2.fromScale(0.42, 0.13)
	TweenService:Create(
		self.levelUpToast,
		TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = targetSize }
	):Play()
	task.delay(3, function()
		if self._levelUpToken == token and self.levelUpToast then
			self.levelUpToast.Visible = false
		end
	end)
end

function MatchController:_onMatchEnd(payload)
	self._currentMapId = nil
	self._currentPromptId = nil
	self._currentPromptResolved = true
	self._lastComboCount = 0
	if self._timerConn then
		self._timerConn:Disconnect()
		self._timerConn = nil
	end
	self._weapon:setEnabled(false)
	if self._paint then
		self._paint:setEnabled(false)
	end
	self._hud:setInMatch(false)

	-- Drop match HUD + any lingering map-specific UI.
	self.matchHUD.Visible = false
	self.bpHUD.Visible = false
	self.feedHUD.Visible = false
	self.promptFrame.Visible = false
	if self.comboBadge then
		self.comboBadge.Visible = false
	end
	if self.actionPrompt then
		self.actionPrompt.Visible = false
	end
	if self.hintBanner then
		self.hintBanner.Visible = false
	end
	if self.scorePop then
		self.scorePop.Visible = false
	end
	if self.levelUpToast then
		self.levelUpToast.Visible = false
	end
	if self.notifPrompt then
		self.notifPrompt.Visible = false
	end
	-- Reset reassure cooldown so the next match starts clean.
	self._lastReassureAt = 0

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

	self:_renderStandings(payload.sessionStandings, payload.matchWinnerIds)

	-- Hide after grace period and bring back hub banner. If a certificate is
	-- queued (player just completed every map this session), show that
	-- instead of snapping back so they can read + screenshot it.
	task.delay(6, function()
		self.resultsOverlay.Visible = false
		if self._pendingCert then
			local cert = self._pendingCert
			self._pendingCert = nil
			self:_showCertificate(cert)
		else
			self.hubBanner.Visible = true
		end
	end)
end

function MatchController:_showCertificate(payload)
	local isChampion = payload.isChampion == true
	local accent = isChampion and Color3.fromRGB(255, 220, 80) or Color3.fromRGB(200, 200, 220)
	local headlineText = isChampion and "CIVILITY CHAMPION" or "CIVILITY HALL OF FAME"
	local citation
	if isChampion then
		citation = string.format(
			"For winning more matches than anyone else this session — %d wins out of %d total scored.",
			payload.wins or 0,
			payload.totalScore or 0
		)
	else
		local rankLabel = (payload.rank and payload.rank > 0)
				and string.format("#%d of %d", payload.rank, payload.totalPlayers or 0)
			or "participant"
		citation = string.format(
			"For completing every civility challenge in the rotation — %d wins, ranked %s. Big W for showing up and finishing the run.",
			payload.wins or 0,
			rankLabel
		)
	end

	-- Theme the card colors.
	if self.certStroke then
		self.certStroke.Color = accent
	end
	if self.certInnerStroke then
		self.certInnerStroke.Color = accent
	end
	if self.certAvatarStroke then
		self.certAvatarStroke.Color = accent
	end
	self.certTitle.Text = headlineText
	self.certTitle.TextColor3 = accent
	self.certName.Text = string.upper(localPlayer.DisplayName)
	self.certCitation.Text = citation
	self.certFooter.Text =
		string.format("Awarded %s · GOOD VIBEZ MINIGAMEZ · TECH FOR GOOD HACKATHON", os.date("%B %d, %Y"))

	-- Avatar fetch — pcall around the network call so a failure doesn't blank the cert.
	task.spawn(function()
		local ok, url = pcall(function()
			return Players:GetUserThumbnailAsync(
				localPlayer.UserId,
				Enum.ThumbnailType.HeadShot,
				Enum.ThumbnailSize.Size420x420
			)
		end)
		if ok and self.certAvatar then
			self.certAvatar.Image = url
		end
	end)

	-- Per-map breakdown.
	for _, child in self.certStats:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for _, mapId in Maps.ALL do
		local meta = Maps.META[mapId]
		local mapWins = (payload.perMap and payload.perMap[mapId]) or 0

		local cell = Instance.new("Frame")
		-- 3 cells × 0.30 + 2 × 10px padding ≈ 0.92 of stats row → centered.
		cell.Size = UDim2.fromScale(0.3, 1)
		cell.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
		cell.BorderSizePixel = 0
		cell.ZIndex = 84
		cell.Parent = self.certStats
		local cellCorner = Instance.new("UICorner")
		cellCorner.CornerRadius = UDim.new(0, 8)
		cellCorner.Parent = cell
		local cellStroke = Instance.new("UIStroke")
		cellStroke.Color = meta and meta.color or Color3.fromRGB(120, 120, 140)
		cellStroke.Thickness = 1
		cellStroke.Transparency = 0.4
		cellStroke.Parent = cell

		local mapLbl = Instance.new("TextLabel")
		mapLbl.BackgroundTransparency = 1
		mapLbl.Position = UDim2.fromScale(0.05, 0.1)
		mapLbl.Size = UDim2.fromScale(0.9, 0.4)
		mapLbl.Text = meta and meta.title or mapId
		mapLbl.TextColor3 = meta and meta.color or Color3.fromRGB(220, 220, 235)
		mapLbl.TextScaled = true
		mapLbl.Font = Enum.Font.LuckiestGuy
		mapLbl.ZIndex = 85
		mapLbl.Parent = cell

		local winsLbl = Instance.new("TextLabel")
		winsLbl.BackgroundTransparency = 1
		winsLbl.Position = UDim2.fromScale(0.05, 0.5)
		winsLbl.Size = UDim2.fromScale(0.9, 0.45)
		winsLbl.Text = string.format("%dW", mapWins)
		winsLbl.TextColor3 = mapWins > 0 and accent or Color3.fromRGB(140, 140, 160)
		winsLbl.TextScaled = true
		winsLbl.Font = Enum.Font.LuckiestGuy
		winsLbl.ZIndex = 85
		winsLbl.Parent = cell
	end

	self.certOverlay.Visible = true
	-- Auto-dismiss after a generous viewing window so the player isn't trapped
	-- if they wander away from the keyboard.
	task.delay(45, function()
		if self.certOverlay and self.certOverlay.Visible then
			self.certOverlay.Visible = false
			self.hubBanner.Visible = true
		end
	end)
end

function MatchController:_renderStandings(standings, matchWinnerIds)
	if not self.standingsList then
		return
	end
	for _, child in self.standingsList:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	standings = standings or {}
	local winnerSet = {}
	for _, id in matchWinnerIds or {} do
		winnerSet[id] = true
	end

	if #standings == 0 then
		local empty = Instance.new("TextLabel")
		empty.BackgroundTransparency = 1
		empty.Size = UDim2.new(1, 0, 0, 28)
		empty.Text = "—"
		empty.TextColor3 = Color3.fromRGB(140, 140, 160)
		empty.TextScaled = true
		empty.Font = Enum.Font.GothamBold
		empty.ZIndex = 62
		empty.Parent = self.standingsList
		return
	end

	local maxRows = math.min(8, #standings)
	for i = 1, maxRows do
		local entry = standings[i]
		local isMe = entry.userId == localPlayer.UserId
		local justWon = winnerSet[entry.userId] == true

		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 26)
		row.LayoutOrder = i
		row.BackgroundColor3 = isMe and Color3.fromRGB(60, 50, 90) or Color3.fromRGB(28, 24, 40)
		row.BackgroundTransparency = 0.1
		row.BorderSizePixel = 0
		row.ZIndex = 62
		row.Parent = self.standingsList
		local rc = Instance.new("UICorner")
		rc.CornerRadius = UDim.new(0, 4)
		rc.Parent = row

		local rankLbl = Instance.new("TextLabel")
		rankLbl.BackgroundTransparency = 1
		rankLbl.Position = UDim2.new(0, 6, 0, 0)
		rankLbl.Size = UDim2.new(0, 30, 1, 0)
		rankLbl.Text = tostring(i)
		rankLbl.TextColor3 = i == 1 and Color3.fromRGB(255, 220, 80) or Color3.fromRGB(180, 180, 200)
		rankLbl.TextScaled = true
		rankLbl.Font = Enum.Font.LuckiestGuy
		rankLbl.ZIndex = 63
		rankLbl.Parent = row

		local nameLbl = Instance.new("TextLabel")
		nameLbl.BackgroundTransparency = 1
		nameLbl.Position = UDim2.new(0, 38, 0, 0)
		nameLbl.Size = UDim2.new(1, -100, 1, 0)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.Text = (justWon and "▲ " or "") .. tostring(entry.displayName)
		nameLbl.TextColor3 = isMe and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(220, 220, 235)
		nameLbl.TextScaled = true
		nameLbl.Font = Enum.Font.GothamBold
		nameLbl.ZIndex = 63
		nameLbl.Parent = row

		local winsLbl = Instance.new("TextLabel")
		winsLbl.BackgroundTransparency = 1
		winsLbl.AnchorPoint = Vector2.new(1, 0)
		winsLbl.Position = UDim2.new(1, -8, 0, 0)
		winsLbl.Size = UDim2.new(0, 60, 1, 0)
		winsLbl.TextXAlignment = Enum.TextXAlignment.Right
		winsLbl.Text = string.format("%dW", entry.wins or 0)
		winsLbl.TextColor3 = Color3.fromRGB(255, 220, 80)
		winsLbl.TextScaled = true
		winsLbl.Font = Enum.Font.LuckiestGuy
		winsLbl.ZIndex = 63
		winsLbl.Parent = row
	end
end

return MatchController
