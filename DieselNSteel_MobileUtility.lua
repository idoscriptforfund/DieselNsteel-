--[=[
    DIESEL N' STEEL - MOBILE UTILITY
    Version: 2.1

    Roblox Studio LocalScript (client-side utility).
    This script uses only replicated, client-visible Workspace objects.

    Included:
      - Touch-friendly draggable GUI (drag from title bar only)
      - Minimize, maximize, close, and reopen controls
      - Route/destination marker discovery by visible instance names
      - Manual destination selector with direction and distance pointer
      - Occluded world marker for the selected destination
      - Seat-based passenger occupancy estimate for the vehicle you are driving
      - Passenger names when Roblox replicates the seat Occupant
      - Player distance list (information only; no through-wall ESP)
      - Theme and update interval settings
      - Cleanup on GUI destruction

    Important limitations:
      - Diesel N' Steel's internal route/passenger APIs and live instance names
        are not publicly verified here. Destination discovery therefore relies
        on visible Workspace instance names (e.g. Bulakan, Guiguinto,
        Balagtas, Malolos, DropOff, Drop-off, or Destination).
      - Passenger status counts replicated occupied seats in your current
        vehicle. It cannot know how many passengers are still waiting in a
        queue or assigned to your trip by the game's private systems.
      - This is a Studio-side LocalScript, not a Delta executor exploit.
]=]

--============================================================
-- SERVICES / INITIALIZATION
--============================================================

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    return
end

local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local GUI_NAME = "DNS_MobileUtility"

local existing = PlayerGui:FindFirstChild(GUI_NAME)
if existing then
    existing:Destroy()
end

local Config = {
    UpdateInterval = 0.5,
    DestinationScanInterval = 10,
    ShowDestinationBeacon = true,
    ShowDistance = true,
    ShowPassengerNames = true,
    ShowPlayerDistances = true,
    ThemeIndex = 1,
}

local Themes = {
    {
        Name = "Industrial",
        Background = Color3.fromRGB(19, 22, 27),
        Panel = Color3.fromRGB(32, 37, 44),
        Accent = Color3.fromRGB(226, 151, 65),
        Text = Color3.fromRGB(241, 243, 246),
        Muted = Color3.fromRGB(170, 178, 188),
    },
    {
        Name = "Military",
        Background = Color3.fromRGB(21, 28, 23),
        Panel = Color3.fromRGB(36, 47, 38),
        Accent = Color3.fromRGB(133, 184, 111),
        Text = Color3.fromRGB(238, 243, 232),
        Muted = Color3.fromRGB(174, 190, 168),
    },
    {
        Name = "Stealth",
        Background = Color3.fromRGB(17, 17, 23),
        Panel = Color3.fromRGB(33, 33, 43),
        Accent = Color3.fromRGB(143, 128, 218),
        Text = Color3.fromRGB(242, 240, 250),
        Muted = Color3.fromRGB(183, 179, 202),
    },
}

local Theme = Themes[Config.ThemeIndex]
local Running = true
local Connections = {}
local SelectedTarget = nil
local DiscoveredTargets = {}
local LastTargetScan = 0
local LastUpdate = 0
local CurrentVehicleSeat = nil
local CurrentVehicleModel = nil
local BeaconBillboard = nil
local BeaconHighlight = nil
local Dragging = false
local DragInput = nil
local DragStart = nil
local StartPosition = nil
local Minimized = false
local Maximized = false
local ActiveTab = "Route"
local LastPassengerUpdate = 0
local LastPlayerUpdate = 0
local LastPointerUpdate = 0
local NormalSize = UDim2.fromOffset(340, 480)
local NormalPosition = UDim2.new(0.5, -170, 0.5, -240)

local function safeDestroy(instance)
    if instance then
        pcall(function()
            instance:Destroy()
        end)
    end
end

--============================================================
-- GUI HELPERS
--============================================================

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = GUI_NAME
ScreenGui.ResetOnSpawn = false
ScreenGui.IgnoreGuiInset = true
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = PlayerGui

local Main = Instance.new("Frame")
Main.Name = "Main"
Main.Size = NormalSize
Main.Position = NormalPosition
Main.BackgroundColor3 = Theme.Background
Main.BorderSizePixel = 0
Main.ClipsDescendants = true
Main.Parent = ScreenGui

local MainCorner = Instance.new("UICorner")
MainCorner.CornerRadius = UDim.new(0, 11)
MainCorner.Parent = Main

local MainStroke = Instance.new("UIStroke")
MainStroke.Color = Theme.Accent
MainStroke.Thickness = 1.25
MainStroke.Parent = Main

local UIScale = Instance.new("UIScale")
UIScale.Parent = Main

local function updateScale()
    local camera = Workspace.CurrentCamera
    if not camera then
        return
    end

    local viewport = camera.ViewportSize
    local scaleX = viewport.X / 370
    local scaleY = viewport.Y / 560
    UIScale.Scale = math.clamp(math.min(scaleX, scaleY), 0.76, 1)
end

updateScale()

local function newCorner(parent, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, radius or 7)
    corner.Parent = parent
    return corner
end

local function newButton(parent, name, text, size, position)
    local button = Instance.new("TextButton")
    button.Name = name
    button.Size = size
    button.Position = position
    button.BackgroundColor3 = Theme.Panel
    button.TextColor3 = Theme.Text
    button.Text = text
    button.TextSize = 13
    button.Font = Enum.Font.GothamSemibold
    button.BorderSizePixel = 0
    button.AutoButtonColor = true
    button.Parent = parent
    newCorner(button, 7)
    return button
end

local function newLabel(parent, name, text, size, position, textSize)
    local label = Instance.new("TextLabel")
    label.Name = name
    label.Size = size
    label.Position = position
    label.BackgroundColor3 = Theme.Panel
    label.BackgroundTransparency = 0
    label.TextColor3 = Theme.Text
    label.Text = text
    label.TextSize = textSize or 13
    label.Font = Enum.Font.Gotham
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextYAlignment = Enum.TextYAlignment.Center
    label.TextWrapped = true
    label.BorderSizePixel = 0
    label.Parent = parent
    newCorner(label, 7)

    local padding = Instance.new("UIPadding")
    padding.PaddingLeft = UDim.new(0, 10)
    padding.PaddingRight = UDim.new(0, 8)
    padding.Parent = label
    return label
end

local function newSection(parent, title)
    local label = Instance.new("TextLabel")
    label.Name = "Section_" .. title:gsub("%W", "")
    label.Size = UDim2.new(1, -16, 0, 25)
    label.BackgroundTransparency = 1
    label.Text = title
    label.TextColor3 = Theme.Accent
    label.TextSize = 12
    label.Font = Enum.Font.GothamBold
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Parent = parent
    return label
end

local function addPageLayout(page)
    local padding = Instance.new("UIPadding")
    padding.PaddingTop = UDim.new(0, 8)
    padding.PaddingBottom = UDim.new(0, 8)
    padding.PaddingLeft = UDim.new(0, 8)
    padding.PaddingRight = UDim.new(0, 8)
    padding.Parent = page

    local layout = Instance.new("UIListLayout")
    layout.Padding = UDim.new(0, 7)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = page
end

--============================================================
-- TITLE BAR / WINDOW CONTROLS
--============================================================

local TitleBar = Instance.new("Frame")
TitleBar.Name = "TitleBar"
TitleBar.Size = UDim2.new(1, 0, 0, 45)
TitleBar.BackgroundColor3 = Theme.Panel
TitleBar.BorderSizePixel = 0
TitleBar.Parent = Main

local Title = Instance.new("TextLabel")
Title.Name = "Title"
Title.Size = UDim2.new(1, -145, 1, 0)
Title.Position = UDim2.fromOffset(12, 0)
Title.BackgroundTransparency = 1
Title.Text = "DIESEL N' STEEL"
Title.TextColor3 = Theme.Accent
Title.TextSize = 15
Title.Font = Enum.Font.GothamBold
Title.TextXAlignment = Enum.TextXAlignment.Left
Title.Parent = TitleBar

local MinimizeButton = newButton(TitleBar, "Minimize", "−", UDim2.fromOffset(31, 33), UDim2.new(1, -108, 0, 6))
local MaximizeButton = newButton(TitleBar, "Maximize", "□", UDim2.fromOffset(31, 33), UDim2.new(1, -72, 0, 6))
local CloseButton = newButton(TitleBar, "Close", "×", UDim2.fromOffset(31, 33), UDim2.new(1, -36, 0, 6))

local ReopenButton = newButton(ScreenGui, "Reopen", "DNS", UDim2.fromOffset(54, 48), UDim2.new(0, 12, 0.5, -24))
ReopenButton.BackgroundColor3 = Theme.Accent
ReopenButton.TextColor3 = Color3.fromRGB(20, 22, 25)
ReopenButton.Visible = false

local function pointInside(guiObject, point)
    local position = guiObject.AbsolutePosition
    local size = guiObject.AbsoluteSize
    return point.X >= position.X
        and point.X <= position.X + size.X
        and point.Y >= position.Y
        and point.Y <= position.Y + size.Y
end

TitleBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        -- Do not start a drag when the touch began on a title-bar control.
        if pointInside(MinimizeButton, input.Position)
            or pointInside(MaximizeButton, input.Position)
            or pointInside(CloseButton, input.Position) then
            return
        end

        Dragging = true
        DragInput = input
        DragStart = input.Position
        StartPosition = Main.Position
    end
end)

TitleBar.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch then
        DragInput = input
    end
end)

Connections.DragMove = UserInputService.InputChanged:Connect(function(input)
    if not Dragging or not DragStart or not StartPosition then
        return
    end

    if input.UserInputType ~= Enum.UserInputType.MouseMovement
        and input.UserInputType ~= Enum.UserInputType.Touch then
        return
    end

    local delta = input.Position - DragStart
    Main.Position = UDim2.new(
        StartPosition.X.Scale,
        StartPosition.X.Offset + delta.X,
        StartPosition.Y.Scale,
        StartPosition.Y.Offset + delta.Y
    )
end)

Connections.DragEnd = UserInputService.InputEnded:Connect(function(input)
    if input == DragInput
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
        Dragging = false
        DragInput = nil
    end
end)

--============================================================
-- PAGES / TABS
--============================================================

local Body = Instance.new("Frame")
Body.Name = "Body"
Body.Position = UDim2.fromOffset(0, 45)
Body.Size = UDim2.new(1, 0, 1, -45)
Body.BackgroundTransparency = 1
Body.Parent = Main

local TabBar = Instance.new("Frame")
TabBar.Name = "TabBar"
TabBar.Size = UDim2.new(1, 0, 0, 42)
TabBar.BackgroundTransparency = 1
TabBar.Parent = Body

local PageHolder = Instance.new("Frame")
PageHolder.Name = "PageHolder"
PageHolder.Position = UDim2.fromOffset(0, 43)
PageHolder.Size = UDim2.new(1, 0, 1, -43)
PageHolder.BackgroundTransparency = 1
PageHolder.Parent = Body

local Pages = {}
local TabButtons = {}

local function makePage(name)
    local page = Instance.new("ScrollingFrame")
    page.Name = name
    page.Size = UDim2.fromScale(1, 1)
    page.BackgroundTransparency = 1
    page.BorderSizePixel = 0
    page.ScrollBarThickness = 3
    page.ScrollBarImageColor3 = Theme.Accent
    page.AutomaticCanvasSize = Enum.AutomaticSize.Y
    page.CanvasSize = UDim2.new()
    page.Visible = false
    page.Parent = PageHolder
    addPageLayout(page)
    Pages[name] = page
    return page
end

local RoutePage = makePage("Route")
local PassengerPage = makePage("Passengers")
local PlayerPage = makePage("Players")
local SettingsPage = makePage("Settings")

local function switchPage(name)
    ActiveTab = name
    for pageName, page in pairs(Pages) do
        page.Visible = pageName == name
    end
    for tabName, button in pairs(TabButtons) do
        button.BackgroundColor3 = tabName == name and Theme.Accent or Theme.Panel
        button.TextColor3 = tabName == name and Color3.fromRGB(20, 22, 25) or Theme.Text
    end
end

local tabNames = {"Route", "Passengers", "Players", "Settings"}
for index, name in ipairs(tabNames) do
    local button = newButton(
        TabBar,
        "Tab_" .. name,
        string.upper(name),
        UDim2.new(0.25, -5, 0, 32),
        UDim2.new((index - 1) * 0.25, 4, 0, 5)
    )
    button.TextSize = 11
    TabButtons[name] = button
    button.Activated:Connect(function()
        switchPage(name)
    end)
end

switchPage("Route")

--============================================================
-- ROUTE PAGE
--============================================================

newSection(RoutePage, "DESTINATION NAVIGATION")
local DestinationLabel = newLabel(RoutePage, "DestinationLabel", "DESTINATION: NONE SELECTED", UDim2.new(1, 0, 0, 40), UDim2.new())
local DistanceLabel = newLabel(RoutePage, "DistanceLabel", "DISTANCE: --", UDim2.new(1, 0, 0, 36), UDim2.new())
local DirectionLabel = newLabel(RoutePage, "DirectionLabel", "DIRECTION: --", UDim2.new(1, 0, 0, 48), UDim2.new(), 19)
DirectionLabel.TextXAlignment = Enum.TextXAlignment.Center

local RefreshTargetsButton = newButton(RoutePage, "RefreshTargets", "SCAN DESTINATION MARKERS", UDim2.new(1, 0, 0, 40), UDim2.new())
local ClearTargetButton = newButton(RoutePage, "ClearTarget", "CLEAR SELECTED DESTINATION", UDim2.new(1, 0, 0, 38), UDim2.new())
newSection(RoutePage, "DETECTED DESTINATIONS — TAP TO SELECT")

local TargetList = Instance.new("Frame")
TargetList.Name = "TargetList"
TargetList.Size = UDim2.new(1, 0, 0, 150)
TargetList.BackgroundTransparency = 1
TargetList.Parent = RoutePage

local TargetLayout = Instance.new("UIListLayout")
TargetLayout.Padding = UDim.new(0, 5)
TargetLayout.SortOrder = Enum.SortOrder.LayoutOrder
TargetLayout.Parent = TargetList

--============================================================
-- PASSENGER PAGE
--============================================================

newSection(PassengerPage, "CURRENT JEEPNEY")
local VehicleLabel = newLabel(PassengerPage, "VehicleLabel", "VEHICLE: NOT SEATED", UDim2.new(1, 0, 0, 38), UDim2.new())
local SeatCountLabel = newLabel(PassengerPage, "SeatCountLabel", "PASSENGER SEATS: -- / --", UDim2.new(1, 0, 0, 42), UDim2.new())
local PassengerStatusLabel = newLabel(PassengerPage, "PassengerStatusLabel", "STATUS: ENTER YOUR JEEPNEY", UDim2.new(1, 0, 0, 48), UDim2.new())
newSection(PassengerPage, "DETECTED OCCUPANTS")
local PassengerList = Instance.new("Frame")
PassengerList.Name = "PassengerList"
PassengerList.Size = UDim2.new(1, 0, 0, 170)
PassengerList.BackgroundTransparency = 1
PassengerList.Parent = PassengerPage

local PassengerLayout = Instance.new("UIListLayout")
PassengerLayout.Padding = UDim.new(0, 5)
PassengerLayout.SortOrder = Enum.SortOrder.LayoutOrder
PassengerLayout.Parent = PassengerList

local PassengerNote = newLabel(
    PassengerPage,
    "PassengerNote",
    "Seat-based estimate only. The game may track waiting or assigned passengers separately.",
    UDim2.new(1, 0, 0, 58),
    UDim2.new(),
    11
)
PassengerNote.TextColor3 = Theme.Muted

--============================================================
-- PLAYER PAGE (INFORMATION ONLY)
--============================================================

newSection(PlayerPage, "VISIBLE PLAYER INFORMATION")
local PlayerNote = newLabel(
    PlayerPage,
    "PlayerNote",
    "Names and approximate distance only. No through-wall player tracking.",
    UDim2.new(1, 0, 0, 46),
    UDim2.new(),
    11
)
PlayerNote.TextColor3 = Theme.Muted

local PlayerList = Instance.new("Frame")
PlayerList.Name = "PlayerList"
PlayerList.Size = UDim2.new(1, 0, 0, 240)
PlayerList.BackgroundTransparency = 1
PlayerList.Parent = PlayerPage

local PlayerLayout = Instance.new("UIListLayout")
PlayerLayout.Padding = UDim.new(0, 5)
PlayerLayout.SortOrder = Enum.SortOrder.LayoutOrder
PlayerLayout.Parent = PlayerList

--============================================================
-- SETTINGS PAGE
--============================================================

newSection(SettingsPage, "DISPLAY & PERFORMANCE")
local UpdateRateLabel = newLabel(SettingsPage, "UpdateRateLabel", "UPDATE INTERVAL: 0.50s", UDim2.new(1, 0, 0, 36), UDim2.new())
local SlowerButton = newButton(SettingsPage, "Slower", "SLOWER", UDim2.new(0.48, -3, 0, 38), UDim2.new(0, 0, 0, 0))
local FasterButton = newButton(SettingsPage, "Faster", "FASTER", UDim2.new(0.48, -3, 0, 38), UDim2.new(0.52, 3, 0, 0))
local SpeedRow = Instance.new("Frame")
SpeedRow.Name = "SpeedRow"
SpeedRow.Size = UDim2.new(1, 0, 0, 38)
SpeedRow.BackgroundTransparency = 1
SpeedRow.Parent = SettingsPage
SlowerButton.Parent = SpeedRow
FasterButton.Parent = SpeedRow

local ThemeButton = newButton(SettingsPage, "ThemeButton", "THEME: " .. Theme.Name, UDim2.new(1, 0, 0, 40), UDim2.new())
local BeaconToggle = newButton(SettingsPage, "BeaconToggle", "DESTINATION BEACON: ON", UDim2.new(1, 0, 0, 40), UDim2.new())
local DistanceToggle = newButton(SettingsPage, "DistanceToggle", "DISTANCE TEXT: ON", UDim2.new(1, 0, 0, 40), UDim2.new())
local PassengerNamesToggle = newButton(SettingsPage, "PassengerNamesToggle", "PASSENGER NAMES: ON", UDim2.new(1, 0, 0, 40), UDim2.new())
local PlayerDistanceToggle = newButton(SettingsPage, "PlayerDistanceToggle", "PLAYER DISTANCES: ON", UDim2.new(1, 0, 0, 40), UDim2.new())

local SettingsNote = newLabel(
    SettingsPage,
    "SettingsNote",
    "Changes are kept for this session. A slower update interval can reduce work on lower-end phones.",
    UDim2.new(1, 0, 0, 58),
    UDim2.new(),
    11
)
SettingsNote.TextColor3 = Theme.Muted

--============================================================
-- TARGET DISCOVERY / DESTINATION BEACON
--============================================================

local CITY_TOKENS = {"balagtas", "guiguinto", "malolos", "bulakan"}
local MARKER_TOKENS = {"dropoff", "drop-off", "destination", "drop off"}

local function containsAny(text, tokens)
    local lowered = string.lower(text)
    for _, token in ipairs(tokens) do
        if string.find(lowered, token, 1, true) then
            return true
        end
    end
    return false
end

local function getTargetPosition(instance)
    if not instance or not instance.Parent then
        return nil
    end

    if instance:IsA("BasePart") then
        return instance.Position
    end

    if instance:IsA("Model") then
        local ok, pivot = pcall(function()
            return instance:GetPivot()
        end)
        if ok and pivot then
            return pivot.Position
        end
    end

    return nil
end

local function isInsideMatchingModel(instance)
    local ancestor = instance.Parent
    while ancestor and ancestor ~= Workspace do
        if ancestor:IsA("Model") then
            local name = string.lower(ancestor.Name)
            if containsAny(name, CITY_TOKENS) or containsAny(name, MARKER_TOKENS) then
                return true
            end
        end
        ancestor = ancestor.Parent
    end
    return false
end

local function getTargetDisplayName(instance)
    local name = instance.Name
    local cleaned = name:gsub("_", " "):gsub("%-", " ")
    return cleaned
end

local function clearTargetVisuals()
    safeDestroy(BeaconBillboard)
    safeDestroy(BeaconHighlight)
    BeaconBillboard = nil
    BeaconHighlight = nil
end

local function createTargetVisuals(target)
    clearTargetVisuals()
    if not target or not Config.ShowDestinationBeacon then
        return
    end

    local adornee = target.Instance
    if not adornee or not adornee.Parent then
        return
    end

    if not adornee:IsA("Model") and not adornee:IsA("BasePart") then
        return
    end

    BeaconHighlight = Instance.new("Highlight")
    BeaconHighlight.Name = "DNS_DestinationHighlight"
    BeaconHighlight.Adornee = adornee
    BeaconHighlight.FillColor = Color3.fromRGB(60, 220, 110)
    BeaconHighlight.OutlineColor = Color3.fromRGB(125, 255, 160)
    BeaconHighlight.FillTransparency = 0.82
    BeaconHighlight.OutlineTransparency = 0.05
    BeaconHighlight.DepthMode = Enum.HighlightDepthMode.Occluded
    BeaconHighlight.Parent = Workspace

    local anchor = adornee
    if adornee:IsA("Model") then
        anchor = adornee.PrimaryPart or adornee:FindFirstChildWhichIsA("BasePart", true)
    end

    if anchor and anchor:IsA("BasePart") then
        BeaconBillboard = Instance.new("BillboardGui")
        BeaconBillboard.Name = "DNS_DestinationBillboard"
        BeaconBillboard.Adornee = anchor
        BeaconBillboard.Size = UDim2.fromOffset(190, 42)
        BeaconBillboard.StudsOffset = Vector3.new(0, 4, 0)
        BeaconBillboard.AlwaysOnTop = false
        BeaconBillboard.LightInfluence = 0
        BeaconBillboard.Parent = ScreenGui

        local text = Instance.new("TextLabel")
        text.Size = UDim2.fromScale(1, 1)
        text.BackgroundColor3 = Color3.fromRGB(20, 35, 25)
        text.BackgroundTransparency = 0.12
        text.TextColor3 = Color3.fromRGB(150, 255, 175)
        text.TextStrokeTransparency = 0.35
        text.Font = Enum.Font.GothamBold
        text.TextSize = 13
        text.Text = "DESTINATION: " .. target.Name
        text.Parent = BeaconBillboard
        newCorner(text, 7)
    end
end

local function isDuplicateTarget(list, position, name)
    for _, item in ipairs(list) do
        if item.Name == name and (item.Position - position).Magnitude < 12 then
            return true
        end
        if (item.Position - position).Magnitude < 5 then
            return true
        end
    end
    return false
end

local function rebuildTargetButtons()
    for _, child in ipairs(TargetList:GetChildren()) do
        if child:IsA("TextButton") then
            child:Destroy()
        end
    end

    if #DiscoveredTargets == 0 then
        local empty = newLabel(
            TargetList,
            "NoTargets",
            "No named destination markers found. Try scanning again near the route area.",
            UDim2.new(1, 0, 0, 48),
            UDim2.new(),
            11
        )
        empty.BackgroundTransparency = 0.15
        TargetList.Size = UDim2.new(1, 0, 0, 54)
        return
    end

    local shown = math.min(#DiscoveredTargets, 12)
    for index = 1, shown do
        local target = DiscoveredTargets[index]
        local button = newButton(
            TargetList,
            "Target_" .. index,
            target.Name .. "  •  " .. target.Kind,
            UDim2.new(1, 0, 0, 35),
            UDim2.new()
        )
        button.TextXAlignment = Enum.TextXAlignment.Left
        button.Activated:Connect(function()
            if not target.Instance or not target.Instance.Parent then
                return
            end
            SelectedTarget = target
            DestinationLabel.Text = "DESTINATION: " .. target.Name
            createTargetVisuals(target)
        end)
    end
    TargetList.Size = UDim2.new(1, 0, 0, shown * 40)
end

local function scanDestinations(force)
    local now = os.clock()
    if not force and now - LastTargetScan < Config.DestinationScanInterval then
        return
    end
    LastTargetScan = now

    local found = {}
    local descendants = Workspace:GetDescendants()

    for _, instance in ipairs(descendants) do
        if (instance:IsA("Model") or instance:IsA("BasePart"))
            and not isInsideMatchingModel(instance) then

            local lowerName = string.lower(instance.Name)
            local cityMatch = containsAny(lowerName, CITY_TOKENS)
            local markerMatch = containsAny(lowerName, MARKER_TOKENS)

            if cityMatch or markerMatch then
                local position = getTargetPosition(instance)
                if position and not isDuplicateTarget(found, position, instance.Name) then
                    local kind = markerMatch and "Drop-off / destination" or "Route location"
                    table.insert(found, {
                        Instance = instance,
                        Name = getTargetDisplayName(instance),
                        Position = position,
                        Kind = kind,
                    })
                end
            end
        end
    end

    table.sort(found, function(a, b)
        return a.Name:lower() < b.Name:lower()
    end)

    DiscoveredTargets = found

    if SelectedTarget then
        local stillExists = false
        for _, target in ipairs(DiscoveredTargets) do
            if target.Instance == SelectedTarget.Instance then
                SelectedTarget = target
                stillExists = true
                break
            end
        end
        if not stillExists then
            SelectedTarget = nil
            clearTargetVisuals()
            DestinationLabel.Text = "DESTINATION: MARKER NOT FOUND"
        end
    end

    rebuildTargetButtons()
end

RefreshTargetsButton.Activated:Connect(function()
    scanDestinations(true)
end)

ClearTargetButton.Activated:Connect(function()
    SelectedTarget = nil
    clearTargetVisuals()
    DestinationLabel.Text = "DESTINATION: NONE SELECTED"
    DistanceLabel.Text = "DISTANCE: --"
    DirectionLabel.Text = "--"
end)

--============================================================
-- PLAYER / VEHICLE / PASSENGER DETECTION
--============================================================

local function getCharacterRoot(player)
    local character = player.Character
    if not character then
        return nil
    end
    return character:FindFirstChild("HumanoidRootPart")
end

local function getCurrentSeat()
    local character = LocalPlayer.Character
    if not character then
        return nil
    end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not humanoid then
        return nil
    end
    local seat = humanoid.SeatPart
    if seat and (seat:IsA("Seat") or seat:IsA("VehicleSeat")) then
        return seat
    end
    return nil
end

local function countVehicleSeats(model)
    local count = 0
    if not model then
        return count
    end
    for _, object in ipairs(model:GetDescendants()) do
        if object:IsA("Seat") or object:IsA("VehicleSeat") then
            count += 1
        end
    end
    return count
end

local function findVehicleModel(seat)
    if not seat then
        return nil
    end

    local nearestModel = seat:FindFirstAncestorOfClass("Model")
    local current = nearestModel
    local best = nearestModel

    -- Use the nearest ancestor that contains multiple seats. This avoids
    -- accidentally treating a whole map/model as the jeepney.
    while current do
        best = current
        if countVehicleSeats(current) >= 2 then
            return current
        end
        current = current.Parent and current.Parent:FindFirstAncestorOfClass("Model")
    end

    return best
end

local function getPassengerSeatData(vehicleModel, driverSeat)
    local occupied = 0
    local capacity = 0
    local occupants = {}

    if not vehicleModel then
        return occupied, capacity, occupants
    end

    for _, object in ipairs(vehicleModel:GetDescendants()) do
        if (object:IsA("Seat") or object:IsA("VehicleSeat")) and object ~= driverSeat then
            capacity += 1
            local occupant = object.Occupant
            if occupant then
                occupied += 1
                local character = occupant.Parent
                local occupantPlayer = character and Players:GetPlayerFromCharacter(character)
                local occupantName = occupantPlayer and occupantPlayer.DisplayName or (character and character.Name) or "NPC"
                table.insert(occupants, occupantName)
            end
        end
    end

    table.sort(occupants)
    return occupied, capacity, occupants
end

local function clearDynamicRows(frame)
    for _, child in ipairs(frame:GetChildren()) do
        if child:IsA("TextLabel") or child:IsA("TextButton") then
            child:Destroy()
        end
    end
end

local function updatePassengers()
    local seat = getCurrentSeat()
    CurrentVehicleSeat = seat
    CurrentVehicleModel = findVehicleModel(seat)

    if not seat or not CurrentVehicleModel then
        VehicleLabel.Text = "VEHICLE: NOT SEATED"
        SeatCountLabel.Text = "PASSENGER SEATS: -- / --"
        PassengerStatusLabel.Text = "STATUS: ENTER YOUR JEEPNEY"
        clearDynamicRows(PassengerList)
        return
    end

    VehicleLabel.Text = "VEHICLE: " .. CurrentVehicleModel.Name

    local occupied, capacity, occupants = getPassengerSeatData(CurrentVehicleModel, seat)
    if capacity <= 0 then
        SeatCountLabel.Text = "PASSENGER SEATS: NOT DETECTED"
        PassengerStatusLabel.Text = "STATUS: SEAT DATA UNAVAILABLE"
    else
        SeatCountLabel.Text = string.format("PASSENGER SEATS: %d / %d", occupied, capacity)
        if occupied >= capacity then
            PassengerStatusLabel.Text = "STATUS: ALL DETECTED PASSENGER SEATS OCCUPIED"
        elseif occupied == 0 then
            PassengerStatusLabel.Text = "STATUS: NO OCCUPIED PASSENGER SEATS"
        else
            PassengerStatusLabel.Text = string.format("STATUS: %d EMPTY SEAT(S) REMAIN", capacity - occupied)
        end
    end

    clearDynamicRows(PassengerList)
    if not Config.ShowPassengerNames then
        local hidden = newLabel(PassengerList, "NamesHidden", "Passenger names are hidden in settings.", UDim2.new(1, 0, 0, 35), UDim2.new(), 11)
        hidden.LayoutOrder = 1
        return
    end

    if #occupants == 0 then
        local empty = newLabel(PassengerList, "NoOccupants", "No replicated passenger occupants detected.", UDim2.new(1, 0, 0, 36), UDim2.new(), 11)
        empty.LayoutOrder = 1
    else
        for index, name in ipairs(occupants) do
            local row = newLabel(
                PassengerList,
                "Occupant_" .. index,
                "SEATED  •  " .. name,
                UDim2.new(1, 0, 0, 34),
                UDim2.new(),
                11
            )
            row.LayoutOrder = index
        end
    end
end

local function updatePlayers()
    clearDynamicRows(PlayerList)
    if not Config.ShowPlayerDistances then
        local disabled = newLabel(PlayerList, "PlayerDistancesOff", "Player distance display is disabled.", UDim2.new(1, 0, 0, 36), UDim2.new(), 11)
        disabled.LayoutOrder = 1
        return
    end

    local myRoot = getCharacterRoot(LocalPlayer)
    local rows = {}

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local root = getCharacterRoot(player)
            if root and myRoot then
                local distance = (root.Position - myRoot.Position).Magnitude
                table.insert(rows, {
                    Name = player.DisplayName,
                    Distance = distance,
                })
            end
        end
    end

    table.sort(rows, function(a, b)
        return a.Distance < b.Distance
    end)

    if #rows == 0 then
        local empty = newLabel(PlayerList, "NoPlayers", "No other player characters detected.", UDim2.new(1, 0, 0, 36), UDim2.new(), 11)
        empty.LayoutOrder = 1
        return
    end

    for index, item in ipairs(rows) do
        local row = newLabel(
            PlayerList,
            "Player_" .. index,
            string.format("%s  •  %d studs", item.Name, math.floor(item.Distance)),
            UDim2.new(1, 0, 0, 34),
            UDim2.new(),
            11
        )
        row.LayoutOrder = index
    end
end

--============================================================
-- DESTINATION POINTER UPDATE
--============================================================

local ARROWS = {"↑", "↗", "→", "↘", "↓", "↙", "←", "↖"}

local function getDirectionArrow(targetPosition)
    local camera = Workspace.CurrentCamera
    if not camera then
        return "?"
    end

    local difference = targetPosition - camera.CFrame.Position
    if difference.Magnitude < 0.01 then
        return "●"
    end

    local localDirection = camera.CFrame:VectorToObjectSpace(difference.Unit)
    local angle = math.deg(math.atan2(localDirection.X, -localDirection.Z))
    local index = (math.floor((angle + 22.5) / 45) % 8) + 1
    return ARROWS[index]
end

local function updateDestinationPointer()
    if not SelectedTarget then
        return
    end

    if not SelectedTarget.Instance or not SelectedTarget.Instance.Parent then
        SelectedTarget = nil
        clearTargetVisuals()
        DestinationLabel.Text = "DESTINATION: MARKER LOST"
        DistanceLabel.Text = "DISTANCE: --"
        DirectionLabel.Text = "--"
        return
    end

    local targetPosition = getTargetPosition(SelectedTarget.Instance)
    if not targetPosition then
        return
    end

    local origin
    if CurrentVehicleSeat and CurrentVehicleSeat.Parent then
        origin = CurrentVehicleSeat.Position
    else
        local root = getCharacterRoot(LocalPlayer)
        origin = root and root.Position
    end

    if not origin then
        DistanceLabel.Text = "DISTANCE: WAITING FOR CHARACTER"
        DirectionLabel.Text = "--"
        return
    end

    local distance = (targetPosition - origin).Magnitude
    local arrow = getDirectionArrow(targetPosition)
    DestinationLabel.Text = "DESTINATION: " .. SelectedTarget.Name
    if Config.ShowDistance then
        DistanceLabel.Text = string.format("DISTANCE: %d STUDS", math.floor(distance))
    else
        DistanceLabel.Text = "DISTANCE: HIDDEN"
    end
    DirectionLabel.Text = arrow .. "   " .. (distance < 20 and "AT DESTINATION" or "FOLLOW THE ARROW")
end

--============================================================
-- SETTINGS CALLBACKS / THEMES
--============================================================

local function applyTheme()
    Theme = Themes[Config.ThemeIndex]
    Main.BackgroundColor3 = Theme.Background
    MainStroke.Color = Theme.Accent
    TitleBar.BackgroundColor3 = Theme.Panel
    Title.TextColor3 = Theme.Accent
    ReopenButton.BackgroundColor3 = Theme.Accent

    for _, descendant in ipairs(ScreenGui:GetDescendants()) do
        if descendant:IsA("TextButton") then
            descendant.BackgroundColor3 = Theme.Panel
            descendant.TextColor3 = Theme.Text
        elseif descendant:IsA("TextLabel") then
            if descendant.Name == "Title" or descendant.Name:match("^Section_") then
                descendant.TextColor3 = Theme.Accent
            else
                if descendant.BackgroundTransparency < 1 then
                    descendant.BackgroundColor3 = Theme.Panel
                end
                descendant.TextColor3 = Theme.Text
            end
        elseif descendant:IsA("ScrollingFrame") then
            descendant.ScrollBarImageColor3 = Theme.Accent
        end
    end

    -- Re-apply status-note muted color after generic theme pass.
    PlayerNote.TextColor3 = Theme.Muted
    PassengerNote.TextColor3 = Theme.Muted
    SettingsNote.TextColor3 = Theme.Muted
    for tabName, button in pairs(TabButtons) do
        button.BackgroundColor3 = tabName == ActiveTab and Theme.Accent or Theme.Panel
        button.TextColor3 = tabName == ActiveTab and Color3.fromRGB(20, 22, 25) or Theme.Text
    end
    ThemeButton.Text = "THEME: " .. Theme.Name
end

SlowerButton.Activated:Connect(function()
    Config.UpdateInterval = math.clamp(Config.UpdateInterval + 0.25, 0.25, 2)
    UpdateRateLabel.Text = string.format("UPDATE INTERVAL: %.2fs", Config.UpdateInterval)
end)

FasterButton.Activated:Connect(function()
    Config.UpdateInterval = math.clamp(Config.UpdateInterval - 0.25, 0.25, 2)
    UpdateRateLabel.Text = string.format("UPDATE INTERVAL: %.2fs", Config.UpdateInterval)
end)

ThemeButton.Activated:Connect(function()
    Config.ThemeIndex = (Config.ThemeIndex % #Themes) + 1
    applyTheme()
end)

BeaconToggle.Activated:Connect(function()
    Config.ShowDestinationBeacon = not Config.ShowDestinationBeacon
    BeaconToggle.Text = "DESTINATION BEACON: " .. (Config.ShowDestinationBeacon and "ON" or "OFF")
    if SelectedTarget then
        createTargetVisuals(SelectedTarget)
    else
        clearTargetVisuals()
    end
end)

DistanceToggle.Activated:Connect(function()
    Config.ShowDistance = not Config.ShowDistance
    DistanceToggle.Text = "DISTANCE TEXT: " .. (Config.ShowDistance and "ON" or "OFF")
end)

PassengerNamesToggle.Activated:Connect(function()
    Config.ShowPassengerNames = not Config.ShowPassengerNames
    PassengerNamesToggle.Text = "PASSENGER NAMES: " .. (Config.ShowPassengerNames and "ON" or "OFF")
end)

PlayerDistanceToggle.Activated:Connect(function()
    Config.ShowPlayerDistances = not Config.ShowPlayerDistances
    PlayerDistanceToggle.Text = "PLAYER DISTANCES: " .. (Config.ShowPlayerDistances and "ON" or "OFF")
end)

--============================================================
-- WINDOW CONTROLS
--============================================================

local function setMinimized(state)
    Minimized = state
    Body.Visible = not state
    Main.Size = state and UDim2.fromOffset(340, 45) or NormalSize
end

MinimizeButton.Activated:Connect(function()
    setMinimized(not Minimized)
end)

MaximizeButton.Activated:Connect(function()
    if Minimized then
        setMinimized(false)
    end

    Maximized = not Maximized
    if Maximized then
        NormalSize = UDim2.fromOffset(340, 480)
        NormalPosition = Main.Position
        Main.AnchorPoint = Vector2.new(0.5, 0.5)
        Main.Position = UDim2.fromScale(0.5, 0.5)
        Main.Size = UDim2.new(0.94, 0, 0.82, 0)
    else
        Main.AnchorPoint = Vector2.new(0, 0)
        Main.Size = NormalSize
        Main.Position = NormalPosition
    end
end)

CloseButton.Activated:Connect(function()
    Main.Visible = false
    ReopenButton.Visible = true
end)

ReopenButton.Activated:Connect(function()
    Main.Visible = true
    ReopenButton.Visible = false
end)

--============================================================
-- MAIN UPDATE LOOP / CLEANUP
--============================================================

local function updateAll()
    if not Running then
        return
    end

    pcall(updatePassengers)
    pcall(updateDestinationPointer)
    pcall(updatePlayers)
end

Connections.Heartbeat = RunService.Heartbeat:Connect(function()
    if not Running then
        return
    end

    local now = os.clock()
    if now - LastPassengerUpdate >= Config.UpdateInterval then
        LastPassengerUpdate = now
        pcall(updatePassengers)
    end
    if now - LastPointerUpdate >= math.max(0.15, Config.UpdateInterval) then
        LastPointerUpdate = now
        pcall(updateDestinationPointer)
    end
    -- Player rows change less often, so refresh them less frequently to
    -- avoid rebuilding the list every half-second on mobile devices.
    if now - LastPlayerUpdate >= 2 then
        LastPlayerUpdate = now
        pcall(updatePlayers)
    end

    if now - LastTargetScan >= Config.DestinationScanInterval then
        scanDestinations(false)
    end
end)

Connections.Viewport = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(updateScale)
if Workspace.CurrentCamera then
    Connections.ViewportSize = Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

local function cleanup()
    if not Running then
        return
    end
    Running = false

    for _, connection in pairs(Connections) do
        if connection and connection.Connected then
            connection:Disconnect()
        end
    end

    clearTargetVisuals()
    safeDestroy(ScreenGui)
end

Connections.Destroying = ScreenGui.Destroying:Connect(function()
    if Running then
        Running = false
        for _, connection in pairs(Connections) do
            if connection and connection.Connected then
                connection:Disconnect()
            end
        end
        clearTargetVisuals()
    end
end)

-- Initial discovery and first update.
scanDestinations(true)
updateAll()

print("[DIESEL N' STEEL] Mobile utility initialized. Destination and passenger data are client-visible estimates.")
