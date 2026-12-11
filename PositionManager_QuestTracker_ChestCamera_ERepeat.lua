--[[
    POSITION MANAGER V8 - DELTA EXECUTOR
    ------------------------------------
    Persistent saved positions using Delta file storage.

    X                 = Toggle Fly
    C                 = Toggle Noclip
    V                 = Toggle Macro
    WASD              = Fly movement
    SPACE             = Fly upwards
    LEFT CTRL         = Fly downwards

    Features:
    - Custom position names
    - Save / teleport / delete positions
    - FOLDERS: make folders, then drag locations onto them to organise
        * type a name + press "+ NEW FOLDER"
        * drag a location by its grip / name area and drop it on a folder
        * drop on UNFILED to take a location back out of a folder
        * click a folder's name to collapse / expand it
        * REN renames a folder, DEL deletes it (its locations go to UNFILED)
    - SEARCH box above the list: type to filter locations by name
      (typing a folder's name shows everything inside it; X clears)
    - 2-column list, resizable window (grip in the bottom-right corner)
    - Delete needs a second click to confirm
    - Automatically loads saved positions after rejoining
    - Automatically saves when adding, moving or deleting
    - Fly and noclip
    - MACRO: presses E, waits for it to register, presses 1, teleports through every
      saved location, returns to location 1, repeats. Speed slider next to the
      button (V toggles it). It always stays at the board long enough for the server to
      catch up (before E and after 1), however high the speed is set.
    - CARRY YOUR SAVES TO ANOTHER ACCOUNT / DEVICE (all client side - clipboard + files only):
        * EXPORT (top right) copies all your locations + folders as one piece of text
        * IMPORT (top right) opens a box: paste that text and press IMPORT to merge it in
        * or paste the exported text into EMBEDDED_SAVES near the top of this script - it
          is then merged in automatically every time the script runs
        * merging never deletes or overwrites anything, and never creates duplicates
        (Accounts that use the SAME executor already share the save file automatically.)
    - Draggable, minimisable UI

    SAFE FOR SEVERAL PEOPLE / ACCOUNTS AT ONCE:
    - Everything runs on your own client; nothing is shared through the game, so any number
      of people can run it in the same server without affecting each other.
    - Each Roblox account keeps its OWN save files, so several accounts (or people) using one
      executor at the same time can't overwrite each other's saves. A brand-new account
      starts with a copy of the most recently saved locations. (Set SAVES_PER_ACCOUNT to
      false below to go back to one shared file.)
    - Running the script again replaces the old copy instead of stacking a second window.
    - If anything goes wrong while starting, an error box appears on screen (and in the
      console) instead of nothing happening.

    Files:
      PositionManager_Saves_<account id>.json    (that account's locations)
      PositionManager_Folders_<account id>.json  (that account's folders)
      PositionManager_Saves.json / _Folders.json (latest saves from any account - what a
                                                  brand-new account starts from)
]]

--// STARTUP SAFETY NET
-- A small "starting..." badge appears the moment the script runs. If anything fails while
-- starting, the error is shown in that box (and printed) instead of the script silently
-- doing nothing. When startup finishes, the badge goes away.
local StartupGui = nil

local function showStartup(text, isError)
    pcall(function()
        if not StartupGui then
            StartupGui = Instance.new("ScreenGui")
            StartupGui.Name = "PositionManagerStartup"
            StartupGui.ResetOnSpawn = false

            local parented = pcall(function()
                StartupGui.Parent = game:GetService("CoreGui")
            end)

            if not parented or not StartupGui.Parent then
                StartupGui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
            end

            local badge = Instance.new("TextLabel")
            badge.Name = "Badge"
            badge.Position = UDim2.fromOffset(10, 10)
            badge.Size = UDim2.fromOffset(300, 28)
            badge.BackgroundColor3 = Color3.fromRGB(23, 25, 32)
            badge.TextColor3 = Color3.fromRGB(240, 240, 245)
            badge.Font = Enum.Font.GothamSemibold
            badge.TextSize = 13
            badge.TextWrapped = true
            badge.TextXAlignment = Enum.TextXAlignment.Left
            badge.TextYAlignment = Enum.TextYAlignment.Top
            badge.Parent = StartupGui
        end

        local badge = StartupGui:FindFirstChild("Badge")
        badge.Text = text

        if isError then
            badge.Size = UDim2.new(1, -20, 0, 170)
            badge.BackgroundColor3 = Color3.fromRGB(90, 30, 35)
            badge.TextSize = 12
        end
    end)
end

print("[Position Manager] starting...")
showStartup("Position Manager: starting...", false)

local startupOk, startupError = xpcall(function()

--// ONE COPY AT A TIME
-- Running the script again replaces the old copy (instead of stacking a second window and
-- making X / C / V toggle twice).
local sharedEnv = (type(getgenv) == "function" and getgenv()) or _G
local INSTANCE = {}

-- If this executor doesn't let scripts share data between runs, skip the one-copy check
-- (everything else still works) instead of failing to start.
if not pcall(function()
    sharedEnv.PositionManagerProbe = true
    sharedEnv.PositionManagerProbe = nil
end) then
    sharedEnv = {}
end

if type(sharedEnv.PositionManagerCleanup) == "function" then
    pcall(sharedEnv.PositionManagerCleanup)
end

sharedEnv.PositionManagerInstance = INSTANCE

--// SERVICES
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local GuiService = game:GetService("GuiService")

local Player = Players.LocalPlayer

--// SETTINGS
-- Each Roblox account keeps its own save files, so several accounts / people using one
-- executor at the same time can't overwrite each other. A copy of the latest saves is also
-- kept in the shared files below, which is what a brand-new account starts from.
local SAVES_PER_ACCOUNT = true

local ACCOUNT_ID = tostring(Players.LocalPlayer and Players.LocalPlayer.UserId or "unknown")
local SHARED_FILE_NAME = "PositionManager_Saves.json"
local SHARED_FOLDER_FILE_NAME = "PositionManager_Folders.json"
local FILE_NAME = SAVES_PER_ACCOUNT and ("PositionManager_Saves_" .. ACCOUNT_ID .. ".json") or SHARED_FILE_NAME
local FOLDER_FILE_NAME = SAVES_PER_ACCOUNT and ("PositionManager_Folders_" .. ACCOUNT_ID .. ".json") or SHARED_FOLDER_FILE_NAME
local FLY_SPEED = 75

--// CARRY YOUR SAVES TO ANOTHER ACCOUNT / DEVICE
-- 1) On the account that has your saves, press EXPORT (it copies everything).
-- 2) In the copy of this script you run on the other account, paste that text between
--    the two [==[ and ]==] markers below.
-- Every time the script runs it merges those saves in automatically (nothing is ever
-- duplicated or overwritten). Leave it empty if you don't need it.
local EMBEDDED_SAVES = [==[]==]

--// EXECUTOR FILE SUPPORT
local fileSupported =
    type(writefile) == "function"
    and type(readfile) == "function"

local function saveJson(fileName, data)
    if not fileSupported then
        warn("[Position Manager] Delta file functions unavailable.")
        return false
    end

    local success, err = pcall(function()
        writefile(fileName, HttpService:JSONEncode(data))
    end)

    if not success then
        warn("[Position Manager] Save failed:", err)
        return false
    end

    return true
end

local function loadJson(fileName)
    if not fileSupported then
        warn("[Position Manager] File storage unavailable.")
        return {}
    end

    if type(isfile) == "function" then
        local ok, exists = pcall(isfile, fileName)
        if not ok or not exists then
            return {}
        end
    end

    local success, result = pcall(function()
        return HttpService:JSONDecode(readfile(fileName))
    end)

    if success and type(result) == "table" then
        return result
    end

    warn("[Position Manager] " .. fileName .. " couldn't be read.")
    return {}
end

local function saveFile(data)
    local ok = saveJson(FILE_NAME, data)

    -- Keep a "latest saves" copy that brand-new accounts start from
    if SAVES_PER_ACCOUNT then
        saveJson(SHARED_FILE_NAME, data)
    end

    return ok
end

-- Loads this account's file. The very first time an account runs the script it has no file
-- yet, so it starts from the latest saves (the shared copy) - this is how your locations
-- "travel over" to a new account on the same executor.
local function loadWithSeed(fileName, sharedName)
    if SAVES_PER_ACCOUNT and fileSupported and type(isfile) == "function" then
        local ok, exists = pcall(isfile, fileName)

        if ok and not exists then
            local seed = loadJson(sharedName)

            if #seed > 0 then
                saveJson(fileName, seed)
                return seed
            end
        end
    end

    return loadJson(fileName)
end

--// POSITION DATA
-- Each entry: { name = "...", cframe = {12 numbers}, folder = "<folder id>" or nil }
-- (the extra "folder" field is ignored by older versions of the script)
local savedPositions = loadWithSeed(FILE_NAME, SHARED_FILE_NAME)

--// FOLDER DATA
-- Each folder: { id = "<guid>", name = "...", collapsed = true/false }
local function loadFolders()
    local raw = loadWithSeed(FOLDER_FILE_NAME, SHARED_FOLDER_FILE_NAME)
    local clean = {}

    for _, f in ipairs(raw) do
        if type(f) == "table" and type(f.id) == "string" and type(f.name) == "string" then
            table.insert(clean, {
                id = f.id,
                name = f.name,
                collapsed = f.collapsed == true
            })
        end
    end

    return clean
end

local folders = loadFolders()

local function saveFolders()
    local ok = saveJson(FOLDER_FILE_NAME, folders)

    if SAVES_PER_ACCOUNT then
        saveJson(SHARED_FOLDER_FILE_NAME, folders)
    end

    return ok
end

--// CHARACTER HELPERS
local function getCharacter()
    return Player.Character or Player.CharacterAdded:Wait()
end

local function getRoot()
    local character = getCharacter()
    return character:WaitForChild("HumanoidRootPart", 10)
end

--// CONVERT CF TO SAVABLE DATA
local function serializeCFrame(cf)
    return {cf:GetComponents()}
end

local function deserializeCFrame(data)
    if type(data) ~= "table" or #data ~= 12 then
        return nil
    end

    return CFrame.new(table.unpack(data))
end

-- Apply a full saved CFrame (position + facing) while briefly suppressing
-- Humanoid AutoRotate so it cannot immediately overwrite the saved yaw.
local function applySavedCFrame(character, root, cf)
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    local oldAutoRotate
    if humanoid then
        oldAutoRotate = humanoid.AutoRotate
        humanoid.AutoRotate = false
    end

    pcall(function()
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end)
    root.CFrame = cf

    task.wait(0.03)
    if humanoid and oldAutoRotate ~= nil then
        humanoid.AutoRotate = oldAutoRotate
    end
end

--// SAVE POSITION
local function addPosition(name)
    local root = getRoot()
    if not root then return end

    name = tostring(name or "")
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then name = "Position " .. tostring(#savedPositions + 1) end

    local camera = workspace.CurrentCamera
    -- Save the camera's full transform relative to the character root. This captures
    -- its actual orbit offset and pitch/yaw, not just the avatar's facing direction.
    local cameraRelative = camera and root.CFrame:ToObjectSpace(camera.CFrame) or nil

    table.insert(savedPositions, {
        name = name,
        cframe = serializeCFrame(root.CFrame),
        cameraRelative = cameraRelative and serializeCFrame(cameraRelative) or nil
    })
    saveFile(savedPositions)
end

--// TELEPORT
local cameraRestoreToken = 0
local function teleportTo(index)
    local entry = savedPositions[index]
    if not entry then return end
    local cf = deserializeCFrame(entry.cframe)
    if not cf then warn("[Position Manager] Invalid saved position."); return end

    local root = getRoot()
    if not root then return end
    applySavedCFrame(Player.Character, root, cf)

    local relative = deserializeCFrame(entry.cameraRelative)
    local camera = workspace.CurrentCamera
    if not relative or not camera then
        warn("[Position Manager] This point has no saved camera view. Re-save it with the updated script.")
        return
    end

    cameraRestoreToken += 1
    local token = cameraRestoreToken
    local desired = root.CFrame * relative
    -- CameraModule rewrites CFrame during its render step. Reapply immediately after
    -- its update for several frames so the saved view actually sticks.
    task.spawn(function()
        for frame = 1, 4 do
            if token ~= cameraRestoreToken then return end
            RunService.RenderStepped:Wait()
            local currentCamera = workspace.CurrentCamera
            local currentRoot = getRoot()
            if currentCamera and currentRoot then
                desired = currentRoot.CFrame * relative
                currentCamera.CFrame = desired
                currentCamera.Focus = CFrame.new(currentRoot.Position)
            end
        end
    end)
end

--// DELETE POSITION
local function deletePosition(index)
    if not savedPositions[index] then return end

    table.remove(savedPositions, index)
    saveFile(savedPositions)
end

--// FOLDER ACTIONS
local function addFolder(name)
    table.insert(folders, {
        id = HttpService:GenerateGUID(false),
        name = name,
        collapsed = false
    })

    saveFolders()
end

local function deleteFolder(folder)
    -- Locations inside go back to UNFILED
    for _, entry in ipairs(savedPositions) do
        if entry.folder == folder.id then
            entry.folder = nil
        end
    end

    local index = table.find(folders, folder)
    if index then
        table.remove(folders, index)
    end

    saveFile(savedPositions)
    saveFolders()
end

--// SMOOTH FLY SYSTEM
-- Uses gradual velocity changes and an upright, yaw-only orientation.
-- Humanoid state changes are client-side and cannot override server scripts.

local flying = false
local flyConnection
local flyVelocity
local flyGyro
local flyHumanoid
local previousAutoRotate
local previousStateSettings = {}

local FLY_ACCELERATION = 5.5 -- lower = gentler acceleration/deceleration
local FLY_GYRO_P = 4500
local FLY_GYRO_D = 650

local function restoreFlyHumanoid()
    if not flyHumanoid then return end

    if previousAutoRotate ~= nil then
        flyHumanoid.AutoRotate = previousAutoRotate
    end

    for state, wasEnabled in pairs(previousStateSettings) do
        pcall(function()
            flyHumanoid:SetStateEnabled(state, wasEnabled)
        end)
    end

    if flyHumanoid.Health > 0 then
        pcall(function()
            flyHumanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
        end)
    end

    flyHumanoid = nil
    previousAutoRotate = nil
    previousStateSettings = {}
end

local function stopFly()
    flying = false

    if flyConnection then
        flyConnection:Disconnect()
        flyConnection = nil
    end

    if flyVelocity then
        flyVelocity:Destroy()
        flyVelocity = nil
    end

    if flyGyro then
        flyGyro:Destroy()
        flyGyro = nil
    end

    restoreFlyHumanoid()
end

local function startFly()
    local character = getCharacter()
    local root = getRoot()
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if not root or not humanoid or humanoid.Health <= 0 then return end

    stopFly()
    flying = true

    flyHumanoid = humanoid
    previousAutoRotate = humanoid.AutoRotate
    humanoid.AutoRotate = false

    -- Reduce client-side fall/ragdoll state changes while flight is active.
    -- Your server can still apply its own ragdoll/fall-damage rules.
    local statesToControl = {
        Enum.HumanoidStateType.Freefall,
        Enum.HumanoidStateType.FallingDown,
        Enum.HumanoidStateType.Ragdoll
    }

    for _, state in ipairs(statesToControl) do
        local ok, enabled = pcall(function()
            return humanoid:GetStateEnabled(state)
        end)

        if ok then
            previousStateSettings[state] = enabled
            pcall(function()
                humanoid:SetStateEnabled(state, false)
            end)
        end
    end

    pcall(function()
        humanoid:ChangeState(Enum.HumanoidStateType.Flying)
    end)

    flyVelocity = Instance.new("BodyVelocity")
    flyVelocity.Name = "PositionManager_SmoothFlyVelocity"
    flyVelocity.MaxForce = Vector3.new(1e7, 1e7, 1e7)
    flyVelocity.P = 2200
    flyVelocity.Velocity = root.AssemblyLinearVelocity
    flyVelocity.Parent = root

    flyGyro = Instance.new("BodyGyro")
    flyGyro.Name = "PositionManager_SmoothFlyGyro"
    flyGyro.MaxTorque = Vector3.new(1e7, 1e7, 1e7)
    flyGyro.P = FLY_GYRO_P
    flyGyro.D = FLY_GYRO_D
    flyGyro.CFrame = root.CFrame
    flyGyro.Parent = root

    local currentVelocity = root.AssemblyLinearVelocity

    flyConnection = RunService.Heartbeat:Connect(function(dt)
        if not flying or not root.Parent or humanoid.Health <= 0 then
            stopFly()
            return
        end

        local camera = workspace.CurrentCamera
        if not camera then return end

        local direction = Vector3.zero

        if UserInputService:IsKeyDown(Enum.KeyCode.W) then
            direction += camera.CFrame.LookVector
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.S) then
            direction -= camera.CFrame.LookVector
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.A) then
            direction -= camera.CFrame.RightVector
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.D) then
            direction += camera.CFrame.RightVector
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
            direction += Vector3.yAxis
        end
        if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
            direction -= Vector3.yAxis
        end

        if direction.Magnitude > 1 then
            direction = direction.Unit
        end

        local targetVelocity = direction * FLY_SPEED

        -- Frame-rate independent smoothing: eases in and eases to a stop.
        local alpha = 1 - math.exp(-FLY_ACCELERATION * math.max(dt, 0))
        currentVelocity = currentVelocity:Lerp(targetVelocity, alpha)
        flyVelocity.Velocity = currentVelocity

        -- Keep the avatar upright; only rotate toward the camera's horizontal heading.
        local look = camera.CFrame.LookVector
        local flatLook = Vector3.new(look.X, 0, look.Z)

        if flatLook.Magnitude < 0.001 then
            local rootLook = root.CFrame.LookVector
            flatLook = Vector3.new(rootLook.X, 0, rootLook.Z)
        end

        if flatLook.Magnitude > 0.001 then
            flyGyro.CFrame = CFrame.lookAt(
                root.Position,
                root.Position + flatLook.Unit,
                Vector3.yAxis
            )
        end
    end)
end

local function toggleFly()
    if flying then
        stopFly()
    else
        startFly()
    end
end


--// NOCLIP SYSTEM
local noclip = false

local noclipConnection

local function setNoclip(enabled)
    noclip = enabled

    if noclipConnection then
        noclipConnection:Disconnect()
        noclipConnection = nil
    end

    if enabled then
        noclipConnection = RunService.Stepped:Connect(function()
            local character = Player.Character
            if not character then return end

            for _, object in ipairs(character:GetDescendants()) do
                if object:IsA("BasePart") then
                    object.CanCollide = false
                end
            end
        end)
    else
        local character = Player.Character
        if character then
            for _, object in ipairs(character:GetDescendants()) do
                if object:IsA("BasePart") then
                    object.CanCollide = true
                end
            end
        end
    end
end

local function toggleNoclip()
    setNoclip(not noclip)
end

--// UI
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "PositionManagerV8"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

pcall(function()
    ScreenGui.Parent = game:GetService("CoreGui")
end)

if not ScreenGui.Parent then
    ScreenGui.Parent = Player:WaitForChild("PlayerGui")
end

--// UI SIZE SETTINGS
local MIN_W, MIN_H = 300, 400       -- smallest the window can be stretched down to
local DEFAULT_W, DEFAULT_H = 440, 610
local LIST_TOP = 304                 -- where the saved-locations list starts
local LIST_BOTTOM_RESERVE = 34       -- space under the list for the status bar

local function getViewport()
    local camera = workspace.CurrentCamera
    return camera and camera.ViewportSize or Vector2.new(1280, 720)
end

-- Start at a size that fits the screen (helps on phones/small windows)
local viewport = getViewport()
local startW = math.clamp(DEFAULT_W, MIN_W, math.max(MIN_W, viewport.X - 60))
local startH = math.clamp(DEFAULT_H, MIN_H, math.max(MIN_H, viewport.Y - 60))

local Main = Instance.new("Frame")
Main.Size = UDim2.fromOffset(startW, startH)
Main.Position = UDim2.fromOffset(30, 20)
Main.BackgroundColor3 = Color3.fromRGB(23, 25, 32)
Main.BorderSizePixel = 0
Main.Parent = ScreenGui

local expandedSize = Main.Size

local MainCorner = Instance.new("UICorner")
MainCorner.CornerRadius = UDim.new(0, 10)
MainCorner.Parent = Main

local MainStroke = Instance.new("UIStroke")
MainStroke.Color = Color3.fromRGB(75, 85, 110)
MainStroke.Thickness = 1
MainStroke.Parent = Main

local function createLabel(parent, text, size, position, textSize)
    local label = Instance.new("TextLabel")
    label.Size = size
    label.Position = position
    label.BackgroundTransparency = 1
    label.Text = text
    label.TextColor3 = Color3.fromRGB(240, 240, 245)
    label.TextSize = textSize or 14
    label.Font = Enum.Font.Gotham
    label.Parent = parent
    return label
end

local function createButton(parent, text, size, position, color)
    local button = Instance.new("TextButton")
    button.Size = size
    button.Position = position
    button.BackgroundColor3 = color or Color3.fromRGB(55, 65, 85)
    button.Text = text
    button.TextColor3 = Color3.new(1, 1, 1)
    button.TextSize = 13
    button.Font = Enum.Font.GothamSemibold
    button.BorderSizePixel = 0
    button.AutoButtonColor = true
    button.Parent = parent

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 6)
    corner.Parent = button

    return button
end

local function trim(text)
    text = tostring(text or "")
    text = text:gsub("^%s+", "")
    text = text:gsub("%s+$", "")
    return text
end

--// EXPORT / IMPORT (carry your saves to another account or device)
-- Everything below is client side: it only uses text, the clipboard and executor files.

-- All your locations + folders as one piece of text
local function exportText()
    return HttpService:JSONEncode({
        app = "PositionManager",
        version = 1,
        folders = folders,
        positions = savedPositions,
    })
end

-- A location is usable if it has 12 position numbers
local function validEntry(entry)
    if type(entry) ~= "table" or type(entry.cframe) ~= "table" or #entry.cframe ~= 12 then
        return false
    end

    for _, value in ipairs(entry.cframe) do
        if type(value) ~= "number" then
            return false
        end
    end

    return true
end

-- Same name + same position (to 3 decimals) = same location
local function entryKey(entry)
    local parts = {}

    for i, value in ipairs(entry.cframe) do
        parts[i] = string.format("%.3f", value)
    end

    return tostring(entry.name) .. "|" .. table.concat(parts, ",")
end

-- Merges exported text into your saves. It NEVER removes or overwrites anything:
-- folders you already have are reused, and locations you already have are skipped.
-- Returns (locationsAdded, foldersAdded), or (nil, "what went wrong").
local function importText(text)
    text = trim(text)

    if text == "" then
        return nil, "nothing to import"
    end

    local ok, data = pcall(function()
        return HttpService:JSONDecode(text)
    end)

    if not ok or type(data) ~= "table" or type(data.positions) ~= "table" then
        return nil, "that doesn't look like text copied with EXPORT"
    end

    -- Folders: add any you don't have yet (matched by id)
    local haveFolder = {}
    for _, f in ipairs(folders) do
        haveFolder[f.id] = true
    end

    local foldersAdded = 0

    if type(data.folders) == "table" then
        for _, f in ipairs(data.folders) do
            if type(f) == "table" and type(f.id) == "string" and type(f.name) == "string"
                and not haveFolder[f.id] then

                table.insert(folders, {
                    id = f.id,
                    name = f.name,
                    collapsed = f.collapsed == true,
                })
                haveFolder[f.id] = true
                foldersAdded += 1
            end
        end
    end

    -- Locations: add any you don't have yet
    local haveEntry = {}
    for _, entry in ipairs(savedPositions) do
        if validEntry(entry) then
            haveEntry[entryKey(entry)] = true
        end
    end

    local locationsAdded = 0

    for _, entry in ipairs(data.positions) do
        if validEntry(entry) and type(entry.name) == "string" then
            local key = entryKey(entry)

            if not haveEntry[key] then
                haveEntry[key] = true

                table.insert(savedPositions, {
                    name = entry.name,
                    cframe = entry.cframe,
                    folder = (type(entry.folder) == "string" and haveFolder[entry.folder]) and entry.folder or nil,
                })
                locationsAdded += 1
            end
        end
    end

    if locationsAdded > 0 then
        saveFile(savedPositions)
    end

    if foldersAdded > 0 then
        saveFolders()
    end

    return locationsAdded, foldersAdded
end

-- Puts text on your clipboard using whatever your executor offers. Returns true if it worked.
local function copyToClipboard(text)
    local setter = (type(setclipboard) == "function" and setclipboard)
        or (type(toclipboard) == "function" and toclipboard)
        or (type(set_clipboard) == "function" and set_clipboard)

    if not setter then
        return false
    end

    return (pcall(setter, text))
end

--// HEADER
local Header = createLabel(
    Main,
    "POSITION MANAGER  V8",
    UDim2.new(1, -175, 0, 38),
    UDim2.fromOffset(12, 0),
    15
)
Header.TextXAlignment = Enum.TextXAlignment.Left
Header.TextTruncate = Enum.TextTruncate.AtEnd
Header.Font = Enum.Font.GothamBold

local Minimise = createButton(
    Main,
    "—",
    UDim2.fromOffset(28, 25),
    UDim2.new(1, -38, 0, 6)
)

-- Carry-over buttons (see EXPORT / IMPORT near the top of this file)
local ExportButton = createButton(
    Main,
    "EXPORT",
    UDim2.fromOffset(54, 25),
    UDim2.new(1, -164, 0, 6),
    Color3.fromRGB(70, 95, 130)
)
ExportButton.TextSize = 11

local ImportButton = createButton(
    Main,
    "IMPORT",
    UDim2.fromOffset(54, 25),
    UDim2.new(1, -104, 0, 6),
    Color3.fromRGB(70, 95, 130)
)
ImportButton.TextSize = 11

--// DRAGGING + RESIZING STATE (window)
local dragging = false
local dragStart
local startPosition

local resizing = false
local resizeStart
local resizeStartSize

Header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        dragging = true
        dragStart = input.Position
        startPosition = Main.Position
    end
end)

--// RESIZE HANDLE (bottom-right corner)
-- Three little diagonal lines for the grip look, with an invisible
-- button on top to catch the mouse/touch input.
for _, grip in ipairs({ {2, 6}, {5, 14}, {8, 22} }) do
    local offset, length = grip[1], grip[2]

    local line = Instance.new("Frame")
    line.AnchorPoint = Vector2.new(0.5, 0.5)
    line.Size = UDim2.fromOffset(length, 2)
    line.Position = UDim2.new(1, -2 - offset, 1, -2 - offset)
    line.Rotation = -45
    line.BackgroundColor3 = Color3.fromRGB(135, 148, 178)
    line.BorderSizePixel = 0
    line.ZIndex = 5
    line.Parent = Main
end

local ResizeHandle = Instance.new("TextButton")
ResizeHandle.Name = "ResizeHandle"
ResizeHandle.Size = UDim2.fromOffset(28, 28)
ResizeHandle.Position = UDim2.new(1, -28, 1, -28)
ResizeHandle.BackgroundTransparency = 1
ResizeHandle.Text = ""
ResizeHandle.AutoButtonColor = false
ResizeHandle.ZIndex = 6
ResizeHandle.Parent = Main

ResizeHandle.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then

        resizing = true
        resizeStart = input.Position
        resizeStartSize = Main.AbsoluteSize
    end
end)

UserInputService.InputChanged:Connect(function(input)
    local isMove = input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch

    if not isMove then return end

    if dragging then
        local delta = input.Position - dragStart

        Main.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end

    if resizing then
        local delta = input.Position - resizeStart
        local vp = getViewport()

        local newW = math.clamp(resizeStartSize.X + delta.X, MIN_W, math.max(MIN_W, vp.X))
        local newH = math.clamp(resizeStartSize.Y + delta.Y, MIN_H, math.max(MIN_H, vp.Y))

        Main.Size = UDim2.fromOffset(newW, newH)
        expandedSize = Main.Size
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
        resizing = false
    end
end)

--// COLLAPSING
local minimized = false

Minimise.MouseButton1Click:Connect(function()
    minimized = not minimized

    if minimized then
        expandedSize = Main.Size
        Main.Size = UDim2.fromOffset(Main.AbsoluteSize.X, 40)
    else
        Main.Size = expandedSize
    end

    for _, child in ipairs(Main:GetChildren()) do
        if child:IsA("GuiObject") and child ~= Header and child ~= Minimise
            and child.Name ~= "ImportPanel" then
            child.Visible = not minimized
        end
    end
end)

--// NAME INPUT (used for both locations and folders)
local NameInput = Instance.new("TextBox")
NameInput.Size = UDim2.new(1, -24, 0, 32)
NameInput.Position = UDim2.fromOffset(12, 45)
NameInput.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
NameInput.TextColor3 = Color3.new(1, 1, 1)
NameInput.PlaceholderText = "Enter a name (location or folder)..."
NameInput.PlaceholderColor3 = Color3.fromRGB(155, 155, 165)
NameInput.Text = ""
NameInput.ClearTextOnFocus = false
NameInput.Font = Enum.Font.Gotham
NameInput.TextSize = 13
NameInput.Parent = Main

Instance.new("UICorner", NameInput).CornerRadius = UDim.new(0, 6)

--// SAVE BUTTON
local SaveButton = createButton(
    Main,
    "＋  SAVE CURRENT POSITION",
    UDim2.new(1, -24, 0, 34),
    UDim2.fromOffset(12, 85),
    Color3.fromRGB(45, 125, 90)
)

--// FLY / NOCLIP BUTTONS
local FlyButton = createButton(
    Main,
    "FLY: OFF  [X]",
    UDim2.new(0.5, -16, 0, 32),
    UDim2.fromOffset(12, 128),
    Color3.fromRGB(55, 85, 145)
)

local NoclipButton = createButton(
    Main,
    "NOCLIP: OFF  [C]",
    UDim2.new(0.5, -16, 0, 32),
    UDim2.new(0.5, 4, 0, 128),
    Color3.fromRGB(85, 75, 135)
)

--// MACRO CONTROLS (button + speed slider)
local MACRO_MIN_SPEED, MACRO_MAX_SPEED = 1, 60   -- teleports per second
local MACRO_OFF_COLOR = Color3.fromRGB(40, 105, 115)
local MACRO_ON_COLOR = Color3.fromRGB(45, 150, 95)
local macroSpeed = 10

local MacroButton = createButton(
    Main,
    "MACRO: OFF  [V]",
    UDim2.new(0.5, -16, 0, 32),
    UDim2.fromOffset(12, 166),
    MACRO_OFF_COLOR
)

local SpeedFrame = Instance.new("Frame")
SpeedFrame.Size = UDim2.new(0.5, -16, 0, 32)
SpeedFrame.Position = UDim2.new(0.5, 4, 0, 166)
SpeedFrame.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
SpeedFrame.BorderSizePixel = 0
SpeedFrame.Parent = Main

Instance.new("UICorner", SpeedFrame).CornerRadius = UDim.new(0, 6)

local SpeedLabel = createLabel(
    SpeedFrame,
    "SPEED  10 / sec",
    UDim2.new(1, -16, 0, 14),
    UDim2.fromOffset(8, 2),
    11
)
SpeedLabel.TextXAlignment = Enum.TextXAlignment.Left
SpeedLabel.Font = Enum.Font.GothamSemibold

local SpeedTrack = Instance.new("Frame")
SpeedTrack.Size = UDim2.new(1, -24, 0, 6)
SpeedTrack.Position = UDim2.fromOffset(12, 21)
SpeedTrack.BackgroundColor3 = Color3.fromRGB(60, 68, 90)
SpeedTrack.BorderSizePixel = 0
SpeedTrack.Parent = SpeedFrame

Instance.new("UICorner", SpeedTrack).CornerRadius = UDim.new(1, 0)

local SpeedFill = Instance.new("Frame")
SpeedFill.Size = UDim2.new(0, 0, 1, 0)
SpeedFill.BackgroundColor3 = Color3.fromRGB(80, 170, 220)
SpeedFill.BorderSizePixel = 0
SpeedFill.Parent = SpeedTrack

Instance.new("UICorner", SpeedFill).CornerRadius = UDim.new(1, 0)

local SpeedKnob = Instance.new("Frame")
SpeedKnob.Size = UDim2.fromOffset(14, 14)
SpeedKnob.AnchorPoint = Vector2.new(0.5, 0.5)
SpeedKnob.Position = UDim2.new(0, 0, 0.5, 0)
SpeedKnob.BackgroundColor3 = Color3.fromRGB(235, 240, 250)
SpeedKnob.BorderSizePixel = 0
SpeedKnob.ZIndex = 2
SpeedKnob.Parent = SpeedTrack

Instance.new("UICorner", SpeedKnob).CornerRadius = UDim.new(1, 0)

-- Invisible button over the whole slider so it's easy to grab (works on touch too)
local SpeedHit = Instance.new("TextButton")
SpeedHit.Size = UDim2.new(1, 0, 1, 0)
SpeedHit.BackgroundTransparency = 1
SpeedHit.Text = ""
SpeedHit.AutoButtonColor = false
SpeedHit.ZIndex = 3
SpeedHit.Parent = SpeedFrame

local function setMacroSpeed(value)
    macroSpeed = math.clamp(math.floor(value + 0.5), MACRO_MIN_SPEED, MACRO_MAX_SPEED)

    local alpha = (macroSpeed - MACRO_MIN_SPEED) / (MACRO_MAX_SPEED - MACRO_MIN_SPEED)
    SpeedFill.Size = UDim2.new(alpha, 0, 1, 0)
    SpeedKnob.Position = UDim2.new(alpha, 0, 0.5, 0)
    SpeedLabel.Text = "SPEED  " .. macroSpeed .. " / sec"
end

local sliderDragging = false

local function setSpeedFromPointer(x)
    local alpha = math.clamp(
        (x - SpeedTrack.AbsolutePosition.X) / math.max(SpeedTrack.AbsoluteSize.X, 1),
        0,
        1
    )
    setMacroSpeed(MACRO_MIN_SPEED + alpha * (MACRO_MAX_SPEED - MACRO_MIN_SPEED))
end

SpeedHit.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        sliderDragging = true
        setSpeedFromPointer(input.Position.X)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if sliderDragging
        and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
        setSpeedFromPointer(input.Position.X)
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        sliderDragging = false
    end
end)

setMacroSpeed(macroSpeed)

--// FOLDER BUTTONS
local NewFolderButton = createButton(
    Main,
    "+ NEW FOLDER",
    UDim2.new(0.5, -16, 0, 28),
    UDim2.fromOffset(12, 204),
    Color3.fromRGB(150, 105, 40)
)
NewFolderButton.TextSize = 12

local ToggleAllButton = createButton(
    Main,
    "COLLAPSE ALL",
    UDim2.new(0.5, -16, 0, 28),
    UDim2.new(0.5, 4, 0, 204),
    Color3.fromRGB(60, 70, 95)
)
ToggleAllButton.TextSize = 12

local ChestMacroButton = createButton(
    Main,
    "CHEST MACRO: OFF  [B]",
    UDim2.new(0.5, -16, 0, 32),
    UDim2.fromOffset(12, 238),
    Color3.fromRGB(125, 85, 45)
)
ChestMacroButton.TextSize = 11

-- Independent Chest Macro speed control, matching the regular macro slider.
local CHEST_MIN_SPEED, CHEST_MAX_SPEED = 1, 60
local chestMacroSpeed = 10
local ChestSpeedFrame = Instance.new("Frame")
ChestSpeedFrame.Size = UDim2.new(0.5, -16, 0, 32)
ChestSpeedFrame.Position = UDim2.new(0.5, 4, 0, 238)
ChestSpeedFrame.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
ChestSpeedFrame.BorderSizePixel = 0
ChestSpeedFrame.Parent = Main
Instance.new("UICorner", ChestSpeedFrame).CornerRadius = UDim.new(0, 6)

local ChestSpeedLabel = createLabel(ChestSpeedFrame, "CHEST SPEED  10 / sec",
    UDim2.new(1, -16, 0, 14), UDim2.fromOffset(8, 2), 10)
ChestSpeedLabel.TextXAlignment = Enum.TextXAlignment.Left
ChestSpeedLabel.Font = Enum.Font.GothamSemibold

local ChestSpeedTrack = Instance.new("Frame")
ChestSpeedTrack.Size = UDim2.new(1, -24, 0, 6)
ChestSpeedTrack.Position = UDim2.fromOffset(12, 21)
ChestSpeedTrack.BackgroundColor3 = Color3.fromRGB(60, 68, 90)
ChestSpeedTrack.BorderSizePixel = 0
ChestSpeedTrack.Parent = ChestSpeedFrame
Instance.new("UICorner", ChestSpeedTrack).CornerRadius = UDim.new(1, 0)
local ChestSpeedFill = Instance.new("Frame")
ChestSpeedFill.Size = UDim2.new(0, 0, 1, 0)
ChestSpeedFill.BackgroundColor3 = Color3.fromRGB(210, 145, 75)
ChestSpeedFill.BorderSizePixel = 0
ChestSpeedFill.Parent = ChestSpeedTrack
Instance.new("UICorner", ChestSpeedFill).CornerRadius = UDim.new(1, 0)
local ChestSpeedKnob = Instance.new("Frame")
ChestSpeedKnob.Size = UDim2.fromOffset(14, 14)
ChestSpeedKnob.AnchorPoint = Vector2.new(0.5, 0.5)
ChestSpeedKnob.Position = UDim2.new(0, 0, 0.5, 0)
ChestSpeedKnob.BackgroundColor3 = Color3.fromRGB(235, 240, 250)
ChestSpeedKnob.BorderSizePixel = 0
ChestSpeedKnob.ZIndex = 2
ChestSpeedKnob.Parent = ChestSpeedTrack
Instance.new("UICorner", ChestSpeedKnob).CornerRadius = UDim.new(1, 0)
local ChestSpeedHit = Instance.new("TextButton")
ChestSpeedHit.Size = UDim2.new(1, 0, 1, 0)
ChestSpeedHit.BackgroundTransparency = 1
ChestSpeedHit.Text = ""
ChestSpeedHit.AutoButtonColor = false
ChestSpeedHit.ZIndex = 3
ChestSpeedHit.Parent = ChestSpeedFrame

local function setChestMacroSpeed(value)
    chestMacroSpeed = math.clamp(math.floor(value + 0.5), CHEST_MIN_SPEED, CHEST_MAX_SPEED)
    local alpha = (chestMacroSpeed - CHEST_MIN_SPEED) / (CHEST_MAX_SPEED - CHEST_MIN_SPEED)
    ChestSpeedFill.Size = UDim2.new(alpha, 0, 1, 0)
    ChestSpeedKnob.Position = UDim2.new(alpha, 0, 0.5, 0)
    ChestSpeedLabel.Text = "CHEST SPEED  " .. chestMacroSpeed .. " / sec"
end
local chestSliderDragging = false
local function setChestSpeedFromPointer(x)
    local alpha = math.clamp((x - ChestSpeedTrack.AbsolutePosition.X) / math.max(ChestSpeedTrack.AbsoluteSize.X, 1), 0, 1)
    setChestMacroSpeed(CHEST_MIN_SPEED + alpha * (CHEST_MAX_SPEED - CHEST_MIN_SPEED))
end
ChestSpeedHit.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        chestSliderDragging = true
        setChestSpeedFromPointer(input.Position.X)
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if chestSliderDragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        setChestSpeedFromPointer(input.Position.X)
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        chestSliderDragging = false
    end
end)
setChestMacroSpeed(chestMacroSpeed)

--// POSITION LIST
-- Count label on the left ("SAVED (55)", or "3 of 55" while searching)
local ListLabel = createLabel(
    Main,
    "SAVED",
    UDim2.fromOffset(92, 26),
    UDim2.fromOffset(12, 272),
    12
)
ListLabel.TextXAlignment = Enum.TextXAlignment.Left
ListLabel.TextTruncate = Enum.TextTruncate.AtEnd
ListLabel.Font = Enum.Font.GothamSemibold

-- Search box: filters the list as you type (matches location names, or a folder's name)
local SearchBox = Instance.new("TextBox")
SearchBox.Name = "SearchBox"
SearchBox.Size = UDim2.new(1, -150, 0, 26)
SearchBox.Position = UDim2.fromOffset(108, 272)
SearchBox.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
SearchBox.TextColor3 = Color3.new(1, 1, 1)
SearchBox.PlaceholderText = "Search locations..."
SearchBox.PlaceholderColor3 = Color3.fromRGB(125, 130, 145)
SearchBox.Text = ""
SearchBox.ClearTextOnFocus = false
SearchBox.Font = Enum.Font.Gotham
SearchBox.TextSize = 12
SearchBox.TextXAlignment = Enum.TextXAlignment.Left
SearchBox.Parent = Main

Instance.new("UICorner", SearchBox).CornerRadius = UDim.new(0, 6)

local SearchPadding = Instance.new("UIPadding")
SearchPadding.PaddingLeft = UDim.new(0, 8)
SearchPadding.Parent = SearchBox

local ClearSearch = createButton(
    Main,
    "X",
    UDim2.fromOffset(26, 26),
    UDim2.new(1, -38, 0, 272),
    Color3.fromRGB(80, 90, 120)
)
ClearSearch.TextSize = 12

local function isSearching()
    return trim(SearchBox.Text) ~= ""
end

-- The list stretches with the window: it always fills the space between
-- the "SAVED LOCATIONS" label and the status bar at the bottom.
local List = Instance.new("ScrollingFrame")
List.Size = UDim2.new(1, -24, 1, -(LIST_TOP + LIST_BOTTOM_RESERVE))
List.Position = UDim2.fromOffset(12, LIST_TOP)
List.BackgroundColor3 = Color3.fromRGB(30, 33, 42)
List.BorderSizePixel = 0
List.ScrollBarThickness = 6
List.ScrollBarImageColor3 = Color3.fromRGB(120, 135, 170)
List.ScrollingDirection = Enum.ScrollingDirection.Y
List.CanvasSize = UDim2.new()
List.Parent = Main

Instance.new("UICorner", List).CornerRadius = UDim.new(0, 6)

local Status = createLabel(
    Main,
    "Ready",
    UDim2.new(1, -52, 0, 22),
    UDim2.new(0, 12, 1, -28),
    11
)
Status.TextColor3 = Color3.fromRGB(155, 185, 220)
Status.TextXAlignment = Enum.TextXAlignment.Left
Status.TextTruncate = Enum.TextTruncate.AtEnd

--// LIST LAYOUT SETTINGS + STATE
-- The list is laid out by hand: [folder header][2-column cards] ... [UNFILED header][cards]
local PAD = 6              -- padding inside the list
local CELL_HEIGHT = 52     -- height of each location card
local CELL_GAP = 6         -- space between cards
local HEADER_H = 30        -- height of a folder header
local HINT_H = 22          -- height of the "drag here" hint line
local SECTION_GAP = 10     -- space between folders

local sections = {}        -- built by refreshList
local listItems = {}       -- every GUI object refreshList creates (so it can clean them up)
local unfiledCollapsed = false
local canvasHeight = 0
local contentWidth = 200

local function isCollapsed(folder)
    if folder then
        return folder.collapsed == true
    end
    return unfiledCollapsed
end

local function anyFolderExpanded()
    for _, f in ipairs(folders) do
        if not f.collapsed then
            return true
        end
    end
    return false
end

-- forward declaration (defined further down)
local refreshList

local function layoutList()
    contentWidth = math.max(List.AbsoluteSize.X - PAD * 2 - List.ScrollBarThickness - 2, 120)
    local cardWidth = math.floor((contentWidth - CELL_GAP) / 2)
    local y = PAD

    for _, sec in ipairs(sections) do
        sec.top = y

        if sec.header then
            sec.header.Position = UDim2.fromOffset(PAD, y)
            sec.header.Size = UDim2.fromOffset(contentWidth, HEADER_H)
            y += HEADER_H
        end

        local hasBody = sec.hint ~= nil or #sec.cards > 0
        if sec.header and hasBody then
            y += CELL_GAP
        end

        if sec.hint then
            sec.hint.Position = UDim2.fromOffset(PAD + 8, y)
            sec.hint.Size = UDim2.fromOffset(contentWidth - 8, HINT_H)
            y += HINT_H
        end

        local count = #sec.cards
        for i, card in ipairs(sec.cards) do
            local col = (i - 1) % 2
            local row = math.floor((i - 1) / 2)

            card.Size = UDim2.fromOffset(cardWidth, CELL_HEIGHT)
            card.Position = UDim2.fromOffset(
                PAD + col * (cardWidth + CELL_GAP),
                y + row * (CELL_HEIGHT + CELL_GAP)
            )
        end

        if count > 0 then
            local rows = math.ceil(count / 2)
            y += rows * CELL_HEIGHT + (rows - 1) * CELL_GAP
        end

        sec.bottom = y + SECTION_GAP / 2
        y += SECTION_GAP
    end

    canvasHeight = y - SECTION_GAP + PAD
    List.CanvasSize = UDim2.fromOffset(0, canvasHeight)
end

List:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutList)

--// DRAG & DROP: drag a location card onto a folder
local DRAG_THRESHOLD = 6          -- pixels you must move before a drag starts
local EDGE_SCROLL_ZONE = 36       -- near the top/bottom of the list, it auto-scrolls
local EDGE_SCROLL_SPEED = 500

local drag = {
    pending = false,
    active = false,
    isTouch = false,
    entry = nil,
    card = nil,
    ghost = nil,
    target = nil,
    offset = Vector2.zero,
    startPointer = Vector2.zero,
    pointer = Vector2.zero,
    connection = nil,
}

-- Highlight drawn over the folder you're hovering while dragging
local dropHighlight = Instance.new("Frame")
dropHighlight.Name = "DropHighlight"
dropHighlight.BackgroundColor3 = Color3.fromRGB(90, 170, 255)
dropHighlight.BackgroundTransparency = 0.82
dropHighlight.BorderSizePixel = 0
dropHighlight.Visible = false
dropHighlight.ZIndex = 10
dropHighlight.Parent = List

Instance.new("UICorner", dropHighlight).CornerRadius = UDim.new(0, 8)

local dropStroke = Instance.new("UIStroke")
dropStroke.Color = Color3.fromRGB(110, 185, 255)
dropStroke.Thickness = 2
dropStroke.Parent = dropHighlight

-- Roblox can report pointer positions and GUI positions in slightly different
-- spaces (the topbar inset). This works out the difference automatically by
-- checking which offset puts the pointer inside the card you just pressed.
local function calibratePointer(input, zone)
    local p = Vector2.new(input.Position.X, input.Position.Y)
    local pos, size = zone.AbsolutePosition, zone.AbsoluteSize
    local inset = GuiService:GetGuiInset()

    for _, offset in ipairs({ Vector2.zero, inset, -inset }) do
        local q = p + offset
        if q.X >= pos.X and q.X <= pos.X + size.X
            and q.Y >= pos.Y and q.Y <= pos.Y + size.Y then
            return offset
        end
    end

    return Vector2.zero
end

local function updateGhost()
    if not drag.ghost then return end

    local origin = Main.AbsolutePosition
    drag.ghost.Position = UDim2.fromOffset(
        drag.pointer.X - origin.X - 24,
        drag.pointer.Y - origin.Y - 14
    )
end

local function updateHover()
    local target = nil
    local P = drag.pointer
    local lp, ls = List.AbsolutePosition, List.AbsoluteSize

    if P.X >= lp.X and P.X <= lp.X + ls.X and P.Y >= lp.Y and P.Y <= lp.Y + ls.Y then
        local canvasY = P.Y - lp.Y + List.CanvasPosition.Y

        for _, sec in ipairs(sections) do
            if canvasY >= sec.top - SECTION_GAP / 2 and canvasY <= sec.bottom then
                target = sec
                break
            end
        end
    end

    drag.target = target

    if target then
        dropHighlight.Position = UDim2.fromOffset(PAD - 3, target.top - 3)
        dropHighlight.Size = UDim2.fromOffset(
            contentWidth + 6,
            (target.bottom - SECTION_GAP / 2) - target.top + 6
        )
        dropHighlight.Visible = true
    else
        dropHighlight.Visible = false
    end
end

local endDrag -- forward declaration

local function startDrag()
    if drag.active or not drag.entry then return end
    drag.active = true

    -- Floating label that follows the pointer
    local ghost = Instance.new("Frame")
    ghost.Size = UDim2.fromOffset(170, 28)
    ghost.BackgroundColor3 = Color3.fromRGB(70, 130, 200)
    ghost.BackgroundTransparency = 0.1
    ghost.BorderSizePixel = 0
    ghost.ZIndex = 30
    ghost.Parent = Main

    Instance.new("UICorner", ghost).CornerRadius = UDim.new(0, 6)

    local ghostLabel = createLabel(
        ghost,
        tostring(drag.entry.name or "Location"),
        UDim2.new(1, -12, 1, 0),
        UDim2.fromOffset(6, 0),
        12
    )
    ghostLabel.Font = Enum.Font.GothamSemibold
    ghostLabel.TextXAlignment = Enum.TextXAlignment.Left
    ghostLabel.TextTruncate = Enum.TextTruncate.AtEnd
    ghostLabel.ZIndex = 31

    drag.ghost = ghost

    -- Dim the card being moved
    if drag.card then
        drag.card.BackgroundTransparency = 0.6
    end

    drag.connection = RunService.Heartbeat:Connect(function(dt)
        if not drag.active then return end

        -- Safety: if the mouse button was released outside the window, cancel
        if not drag.isTouch
            and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
            endDrag(false)
            return
        end

        -- Auto-scroll when the pointer is near the top/bottom edge of the list
        local relY = drag.pointer.Y - List.AbsolutePosition.Y
        local height = List.AbsoluteSize.Y
        local direction = 0

        if relY > -60 and relY < EDGE_SCROLL_ZONE then
            direction = -math.clamp((EDGE_SCROLL_ZONE - relY) / EDGE_SCROLL_ZONE, 0, 2)
        elseif relY < height + 60 and relY > height - EDGE_SCROLL_ZONE then
            direction = math.clamp((relY - (height - EDGE_SCROLL_ZONE)) / EDGE_SCROLL_ZONE, 0, 2)
        end

        if direction ~= 0 then
            local maxScroll = math.max(0, canvasHeight - height)
            local newY = math.clamp(
                List.CanvasPosition.Y + direction * EDGE_SCROLL_SPEED * dt,
                0,
                maxScroll
            )
            List.CanvasPosition = Vector2.new(0, newY)
        end

        updateHover()
    end)

    updateGhost()
    updateHover()
end

function endDrag(drop)
    local wasActive = drag.active
    local entry, card, target = drag.entry, drag.card, drag.target

    drag.pending = false
    drag.active = false
    drag.entry = nil
    drag.card = nil
    drag.target = nil

    if drag.connection then
        drag.connection:Disconnect()
        drag.connection = nil
    end

    if drag.ghost then
        drag.ghost:Destroy()
        drag.ghost = nil
    end

    dropHighlight.Visible = false
    List.ScrollingEnabled = true

    if not wasActive then return end

    if drop and target and entry then
        local newFolderId = target.folder and target.folder.id or nil

        if entry.folder ~= newFolderId then
            entry.folder = newFolderId
            saveFile(savedPositions)

            local where = target.folder and ("\"" .. target.folder.name .. "\"") or "Unfiled"
            Status.Text = "Moved \"" .. tostring(entry.name) .. "\" to " .. where
            refreshList()
            return
        end
    end

    -- Cancelled / dropped in the same place: restore the card
    if card and card.Parent then
        card.BackgroundTransparency = 0
    end
end

local function beginPointerDown(input, zone, entry, card)
    endDrag(false) -- clear any stale state first

    drag.pending = true
    drag.entry = entry
    drag.card = card
    drag.isTouch = input.UserInputType == Enum.UserInputType.Touch
    drag.offset = calibratePointer(input, zone)
    drag.startPointer = Vector2.new(input.Position.X, input.Position.Y) + drag.offset
    drag.pointer = drag.startPointer

    -- On touch screens, stop the list from scrolling while you hold a card
    if drag.isTouch then
        List.ScrollingEnabled = false
    end
end

UserInputService.InputChanged:Connect(function(input)
    if not (drag.pending or drag.active) then return end

    if input.UserInputType ~= Enum.UserInputType.MouseMovement
        and input.UserInputType ~= Enum.UserInputType.Touch then
        return
    end

    drag.pointer = Vector2.new(input.Position.X, input.Position.Y) + drag.offset

    if drag.pending and not drag.active
        and (drag.pointer - drag.startPointer).Magnitude >= DRAG_THRESHOLD then
        startDrag()
    end

    if drag.active then
        updateGhost()
        updateHover()
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1
        and input.UserInputType ~= Enum.UserInputType.Touch then
        return
    end

    if drag.active then
        drag.pointer = Vector2.new(input.Position.X, input.Position.Y) + drag.offset
        updateHover()
        endDrag(true)
    elseif drag.pending then
        endDrag(false)
    end
end)

--// BUILDING THE LIST (cards, hints, headers)
local function createCard(entry, index, hasFolders)
    local entryName = tostring(entry.name or ("Position " .. index))

    local row = Instance.new("Frame")
    row.BackgroundColor3 = Color3.fromRGB(46, 51, 66)
    row.BorderSizePixel = 0
    row.Parent = List
    table.insert(listItems, row)

    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 6)

    local rowStroke = Instance.new("UIStroke")
    rowStroke.Color = Color3.fromRGB(70, 78, 100)
    rowStroke.Thickness = 1
    rowStroke.Parent = row

    -- Little grip lines show the card can be dragged (only once folders exist)
    local nameX = 8
    if hasFolders then
        nameX = 26

        for i = 0, 2 do
            local bar = Instance.new("Frame")
            bar.Size = UDim2.fromOffset(10, 2)
            bar.Position = UDim2.fromOffset(8, 8 + i * 4)
            bar.BackgroundColor3 = Color3.fromRGB(120, 132, 162)
            bar.BorderSizePixel = 0
            bar.Parent = row
        end
    end

    -- Number + name on top
    local name = createLabel(
        row,
        index .. ".  " .. entryName,
        UDim2.new(1, -(nameX + 6), 0, 20),
        UDim2.fromOffset(nameX, 4),
        13
    )
    name.Font = Enum.Font.GothamSemibold
    name.TextXAlignment = Enum.TextXAlignment.Left
    name.TextTruncate = Enum.TextTruncate.AtEnd

    -- Wide teleport button + delete button underneath
    local tp = createButton(
        row,
        "TELEPORT",
        UDim2.new(1, -68, 0, 21),
        UDim2.fromOffset(6, 27),
        Color3.fromRGB(45, 115, 170)
    )
    tp.TextSize = 12

    tp.MouseButton1Click:Connect(function()
        local i = table.find(savedPositions, entry)
        if i then
            teleportTo(i)
            Status.Text = "Teleported to " .. entryName
        end
    end)

    local deleteColor = Color3.fromRGB(155, 60, 65)
    local delete = createButton(
        row,
        "DEL",
        UDim2.fromOffset(50, 21),
        UDim2.new(1, -56, 0, 27),
        deleteColor
    )
    delete.TextSize = 12

    -- Two-click delete: first click arms it, second click confirms.
    local armed = false

    delete.MouseButton1Click:Connect(function()
        if not armed then
            armed = true
            delete.Text = "SURE?"
            delete.BackgroundColor3 = Color3.fromRGB(205, 70, 70)
            Status.Text = "Click again to delete \"" .. entryName .. "\""

            task.delay(2, function()
                if armed and delete.Parent then
                    armed = false
                    delete.Text = "DEL"
                    delete.BackgroundColor3 = deleteColor
                end
            end)
            return
        end

        local i = table.find(savedPositions, entry)
        if i then
            deletePosition(i)
        end
        refreshList()
        Status.Text = "Deleted \"" .. entryName .. "\""
    end)

    -- Drag zone: the top strip of the card (grip + name)
    if hasFolders then
        local zone = Instance.new("TextButton")
        zone.Size = UDim2.new(1, 0, 0, 26)
        zone.Position = UDim2.fromOffset(0, 0)
        zone.BackgroundTransparency = 1
        zone.Text = ""
        zone.AutoButtonColor = false
        zone.ZIndex = 3
        zone.Parent = row

        zone.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1
                or input.UserInputType == Enum.UserInputType.Touch then
                beginPointerDown(input, zone, entry, row)
            end
        end)
    end

    return row
end

local function createHint(text)
    local hint = createLabel(List, text, UDim2.fromOffset(100, HINT_H), UDim2.new(), 11)
    hint.TextColor3 = Color3.fromRGB(130, 140, 160)
    hint.TextXAlignment = Enum.TextXAlignment.Left
    hint.TextTruncate = Enum.TextTruncate.AtEnd
    table.insert(listItems, hint)
    return hint
end

local function createHeader(sec)
    local folder = sec.folder

    local header = Instance.new("Frame")
    header.BackgroundColor3 = folder and Color3.fromRGB(66, 56, 36) or Color3.fromRGB(38, 44, 60)
    header.BorderSizePixel = 0
    header.Parent = List
    table.insert(listItems, header)

    Instance.new("UICorner", header).CornerRadius = UDim.new(0, 6)

    local stroke = Instance.new("UIStroke")
    stroke.Color = folder and Color3.fromRGB(150, 115, 50) or Color3.fromRGB(80, 92, 125)
    stroke.Thickness = 1
    stroke.Parent = header

    local rightSpace = folder and 112 or 6
    local title = folder and folder.name or "UNFILED"
    local marker = sec.collapsed and "[+]  " or "[-]  "

    -- Click the name to collapse / expand
    local nameButton = Instance.new("TextButton")
    nameButton.Size = UDim2.new(1, -(rightSpace + 8), 1, 0)
    nameButton.Position = UDim2.fromOffset(8, 0)
    nameButton.BackgroundTransparency = 1
    nameButton.Text = marker .. title .. "  (" .. sec.count .. ")"
    nameButton.TextColor3 = folder and Color3.fromRGB(250, 230, 185) or Color3.fromRGB(205, 215, 235)
    nameButton.Font = Enum.Font.GothamBold
    nameButton.TextSize = 13
    nameButton.TextXAlignment = Enum.TextXAlignment.Left
    nameButton.TextTruncate = Enum.TextTruncate.AtEnd
    nameButton.AutoButtonColor = false
    nameButton.Parent = header

    nameButton.MouseButton1Click:Connect(function()
        if isSearching() then
            Status.Text = "Clear the search first to collapse/expand folders."
            return
        end

        if folder then
            folder.collapsed = not folder.collapsed
            saveFolders()
        else
            unfiledCollapsed = not unfiledCollapsed
        end
        refreshList()
    end)

    if folder then
        -- Rename box (hidden until REN is pressed)
        local renameBox = Instance.new("TextBox")
        renameBox.Size = UDim2.new(1, -(rightSpace + 8), 1, -8)
        renameBox.Position = UDim2.fromOffset(8, 4)
        renameBox.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
        renameBox.TextColor3 = Color3.new(1, 1, 1)
        renameBox.Font = Enum.Font.Gotham
        renameBox.TextSize = 13
        renameBox.TextXAlignment = Enum.TextXAlignment.Left
        renameBox.ClearTextOnFocus = false
        renameBox.Visible = false
        renameBox.ZIndex = 3
        renameBox.Parent = header

        Instance.new("UICorner", renameBox).CornerRadius = UDim.new(0, 4)

        local ren = createButton(
            header,
            "REN",
            UDim2.fromOffset(44, 22),
            UDim2.new(1, -106, 0, 4),
            Color3.fromRGB(80, 90, 120)
        )
        ren.TextSize = 12

        ren.MouseButton1Click:Connect(function()
            renameBox.Text = folder.name
            renameBox.Visible = true
            nameButton.Visible = false
            renameBox:CaptureFocus()
        end)

        renameBox.FocusLost:Connect(function()
            if not renameBox.Parent then return end

            local newName = trim(renameBox.Text)
            if newName ~= "" and newName ~= folder.name then
                folder.name = newName
                saveFolders()
                Status.Text = "Folder renamed to \"" .. newName .. "\""
            end
            refreshList()
        end)

        -- Two-click folder delete (locations inside are NOT deleted)
        local deleteColor = Color3.fromRGB(155, 60, 65)
        local del = createButton(
            header,
            "DEL",
            UDim2.fromOffset(50, 22),
            UDim2.new(1, -56, 0, 4),
            deleteColor
        )
        del.TextSize = 12

        local armed = false

        del.MouseButton1Click:Connect(function()
            if not armed then
                armed = true
                del.Text = "SURE?"
                del.BackgroundColor3 = Color3.fromRGB(205, 70, 70)
                Status.Text = "Click again to delete folder \"" .. folder.name .. "\" (its locations go to Unfiled)"

                task.delay(2, function()
                    if armed and del.Parent then
                        armed = false
                        del.Text = "DEL"
                        del.BackgroundColor3 = deleteColor
                    end
                end)
                return
            end

            local folderName = folder.name
            local moved = sec.count
            deleteFolder(folder)
            refreshList()
            Status.Text = "Deleted folder \"" .. folderName .. "\" (" .. moved .. " location(s) moved to Unfiled)"
        end)
    end

    return header
end

--// REFRESH LIST
-- scrollToNew = true scrolls to the newest UNFILED location (used after saving one).
-- scrollToTop = true goes back to the top (used when the search text changes).
-- Otherwise the scroll position is kept (so moving/deleting doesn't throw you to the top).
function refreshList(scrollToNew, scrollToTop)
    local savedScroll = List.CanvasPosition

    -- Throw away the old GUI objects
    local old = listItems
    listItems = {}
    for _, item in ipairs(old) do
        item:Destroy()
    end
    sections = {}

    local hasFolders = #folders > 0

    -- Sort locations into their folders (anything without a valid folder = Unfiled)
    local folderById = {}
    for _, f in ipairs(folders) do
        folderById[f.id] = f
    end

    local grouped = {}
    local unfiled = {}

    -- Search filter (matches location names, or a folder's name to show its whole folder)
    local query = string.lower(trim(SearchBox.Text))
    local filtering = query ~= ""
    local shown = 0

    local function matches(text)
        return string.find(string.lower(tostring(text)), query, 1, true) ~= nil
    end

    for index, entry in ipairs(savedPositions) do
        local f = entry.folder and folderById[entry.folder]

        local visible = true
        if filtering then
            visible = matches(entry.name or ("Position " .. index))
                or (f ~= nil and matches(f.name))
        end

        if visible then
            shown += 1

            if f then
                grouped[f.id] = grouped[f.id] or {}
                table.insert(grouped[f.id], { entry = entry, index = index })
            else
                table.insert(unfiled, { entry = entry, index = index })
            end
        end
    end

    local function addSection(folder, group, showHeader)
        -- While searching, hide sections with no matches and ignore collapsed state
        if filtering and #group == 0 then
            return nil
        end

        local sec = {
            folder = folder,
            count = #group,
            cards = {},
            collapsed = (not filtering) and showHeader and isCollapsed(folder) or false,
        }

        if showHeader then
            sec.header = createHeader(sec)
        end

        if not sec.collapsed then
            for _, item in ipairs(group) do
                table.insert(sec.cards, createCard(item.entry, item.index, hasFolders))
            end

            if #group == 0 and showHeader then
                sec.hint = createHint(
                    folder and "Empty - drag locations here"
                    or "Drop a location here to take it out of a folder"
                )
            end
        end

        table.insert(sections, sec)
        return sec
    end

    -- UNFILED goes first (at the top), then your folders.
    -- With no folders the list looks like before (no UNFILED header).
    local unfiledSection = addSection(nil, unfiled, hasFolders)

    for _, f in ipairs(folders) do
        addSection(f, grouped[f.id] or {}, true)
    end

    if filtering and #sections == 0 then
        table.insert(sections, {
            cards = {},
            count = 0,
            hint = createHint("No locations match \"" .. trim(SearchBox.Text) .. "\""),
        })
    end

    layoutList()

    if filtering then
        ListLabel.Text = shown .. " of " .. #savedPositions
    else
        ListLabel.Text = "SAVED  (" .. #savedPositions .. ")"
    end
    ToggleAllButton.Text = anyFolderExpanded() and "COLLAPSE ALL" or "EXPAND ALL"

    task.defer(function()
        task.wait()
        local viewHeight = List.AbsoluteSize.Y
        local maxScroll = math.max(0, canvasHeight - viewHeight)
        local targetY = math.min(savedScroll.Y, maxScroll)

        if scrollToTop then
            targetY = 0
        end

        if scrollToNew and unfiledSection and unfiledSection.bottom then
            -- Bring the bottom of the UNFILED section into view (where a new location lands)
            local newBottom = unfiledSection.bottom - SECTION_GAP / 2 + PAD
            targetY = math.clamp(newBottom - viewHeight, 0, maxScroll)
        end

        List.CanvasPosition = Vector2.new(0, targetY)
    end)
end

--// BUTTON ACTIONS
SaveButton.MouseButton1Click:Connect(function()
    local name = NameInput.Text
    addPosition(name)
    NameInput.Text = ""

    -- Clear any search so the new location is visible
    if SearchBox.Text ~= "" then
        SearchBox.Text = ""
    end

    refreshList(true)

    if fileSupported then
        Status.Text = "Position saved locally!"
    else
        Status.Text = "Saved this session only - file API unavailable."
    end
end)

NewFolderButton.MouseButton1Click:Connect(function()
    local name = trim(NameInput.Text)
    if name == "" then
        name = "Folder " .. (#folders + 1)
    end

    addFolder(name)
    NameInput.Text = ""

    if SearchBox.Text ~= "" then
        SearchBox.Text = ""
    end

    refreshList()

    Status.Text = "Folder \"" .. name .. "\" created - drag locations onto it."
end)

-- Filter the list live as you type (and go back to the top of the results)
SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    refreshList(false, true)
end)

ClearSearch.MouseButton1Click:Connect(function()
    SearchBox.Text = ""
end)

ToggleAllButton.MouseButton1Click:Connect(function()
    if isSearching() then
        Status.Text = "Clear the search first to collapse/expand folders."
        return
    end

    if #folders == 0 then
        Status.Text = "No folders yet - make one with + NEW FOLDER."
        return
    end

    local collapse = anyFolderExpanded()
    for _, f in ipairs(folders) do
        f.collapsed = collapse
    end

    saveFolders()
    refreshList()

    Status.Text = collapse and "All folders collapsed." or "All folders expanded."
end)

--// EXPORT / IMPORT ACTIONS
-- Import box: a panel that covers the window while it's open
local ImportPanel = Instance.new("Frame")
ImportPanel.Name = "ImportPanel"
ImportPanel.Size = UDim2.new(1, -24, 1, -82)
ImportPanel.Position = UDim2.fromOffset(12, 44)
ImportPanel.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
ImportPanel.BorderSizePixel = 0
ImportPanel.Active = true      -- stops clicks falling through to the list underneath
ImportPanel.Visible = false
ImportPanel.ZIndex = 40
ImportPanel.Parent = Main

Instance.new("UICorner", ImportPanel).CornerRadius = UDim.new(0, 8)

local ImportStroke = Instance.new("UIStroke")
ImportStroke.Color = Color3.fromRGB(90, 105, 140)
ImportStroke.Thickness = 1
ImportStroke.Parent = ImportPanel

local ImportTitle = createLabel(
    ImportPanel,
    "IMPORT SAVES",
    UDim2.new(1, -16, 0, 22),
    UDim2.fromOffset(8, 6),
    14
)
ImportTitle.Font = Enum.Font.GothamBold
ImportTitle.TextXAlignment = Enum.TextXAlignment.Left

local ImportHint = createLabel(
    ImportPanel,
    "Paste the text you copied with EXPORT, then press IMPORT. Your current saves are kept - nothing is overwritten or duplicated.",
    UDim2.new(1, -16, 0, 44),
    UDim2.fromOffset(8, 28),
    11
)
ImportHint.TextColor3 = Color3.fromRGB(150, 160, 180)
ImportHint.TextWrapped = true
ImportHint.TextXAlignment = Enum.TextXAlignment.Left
ImportHint.TextYAlignment = Enum.TextYAlignment.Top

local ImportBox = Instance.new("TextBox")
ImportBox.Size = UDim2.new(1, -16, 1, -124)
ImportBox.Position = UDim2.fromOffset(8, 76)
ImportBox.BackgroundColor3 = Color3.fromRGB(35, 39, 50)
ImportBox.TextColor3 = Color3.new(1, 1, 1)
ImportBox.PlaceholderText = "Paste here..."
ImportBox.PlaceholderColor3 = Color3.fromRGB(125, 130, 145)
ImportBox.Text = ""
ImportBox.ClearTextOnFocus = false
ImportBox.MultiLine = true
ImportBox.TextWrapped = true
ImportBox.TextXAlignment = Enum.TextXAlignment.Left
ImportBox.TextYAlignment = Enum.TextYAlignment.Top
ImportBox.ClipsDescendants = true
ImportBox.Font = Enum.Font.Gotham
ImportBox.TextSize = 11
ImportBox.Parent = ImportPanel

Instance.new("UICorner", ImportBox).CornerRadius = UDim.new(0, 6)

local ImportGo = createButton(
    ImportPanel,
    "IMPORT",
    UDim2.new(0.5, -12, 0, 32),
    UDim2.new(0, 8, 1, -40),
    Color3.fromRGB(45, 125, 90)
)

local ImportCancel = createButton(
    ImportPanel,
    "CANCEL",
    UDim2.new(0.5, -12, 0, 32),
    UDim2.new(0.5, 4, 1, -40),
    Color3.fromRGB(100, 70, 75)
)

local function closeImportPanel()
    ImportPanel.Visible = false
    ImportBox.Text = ""
end

ImportButton.MouseButton1Click:Connect(function()
    ImportPanel.Visible = not ImportPanel.Visible

    if ImportPanel.Visible then
        ImportBox:CaptureFocus()
    end
end)

ImportCancel.MouseButton1Click:Connect(closeImportPanel)

ImportGo.MouseButton1Click:Connect(function()
    local locationsAdded, foldersAddedOrError = importText(ImportBox.Text)

    if not locationsAdded then
        Status.Text = "Import failed: " .. tostring(foldersAddedOrError)
        return
    end

    closeImportPanel()
    refreshList()

    Status.Text = "Imported " .. locationsAdded .. " location(s) and " .. foldersAddedOrError .. " folder(s)."
end)

ExportButton.MouseButton1Click:Connect(function()
    local text = exportText()
    local summary = #savedPositions .. " location(s) + " .. #folders .. " folder(s)"

    if copyToClipboard(text) then
        Status.Text = "Copied " .. summary .. " to your clipboard. Paste it into IMPORT on the other account."
        return
    end

    -- No clipboard function in this executor: save it to a file instead
    if fileSupported then
        local ok = pcall(writefile, "PositionManager_Export.txt", text)

        if ok then
            Status.Text = "No clipboard here - saved " .. summary .. " to PositionManager_Export.txt in your executor's workspace folder."
            return
        end
    end

    print(text)
    Status.Text = "No clipboard or file access - the export was printed to the console."
end)

--// MACRO
-- Each round: press E, let it register, press 1, teleport through every saved location
-- in list order, then return to location #MACRO_RETURN_INDEX, then start the next round.
-- The speed slider is read live, so you can change it while the macro runs.
local MACRO_RETURN_INDEX = 1        -- after the last location, return to this one
local MACRO_E_TO_1_DELAY = 0.5      -- seconds to wait after E registers before pressing 1 (raise it if 1 is still too early)
local MACRO_E_REACT_TIMEOUT = 1.5   -- the most it waits for E to register before pressing 1 anyway
local MACRO_ARRIVE_DELAY = 0.3     -- minimum pause after landing at the board before pressing E (the speed slider does NOT change this)
local MACRO_LEAVE_DELAY = 0.4      -- minimum pause after pressing 1 before teleporting away (the speed slider does NOT change this)

local VirtualInputManager = nil
pcall(function()
    VirtualInputManager = game:GetService("VirtualInputManager")
end)

-- Lets the macro see when E has really "taken" at the board: the game fires
-- PromptTriggered whenever you trigger a proximity prompt.
local ProximityPromptService = nil
pcall(function()
    ProximityPromptService = game:GetService("ProximityPromptService")
end)

local lastPromptTrigger = 0       -- os.clock() of the last time YOU triggered a prompt
local macroSawPrompt = false      -- true once E has triggered a prompt for you at least once

if ProximityPromptService then
    pcall(function()
        ProximityPromptService.PromptTriggered:Connect(function(_, whoTriggered)
            if whoTriggered == Player then
                lastPromptTrigger = os.clock()
                macroSawPrompt = true
            end
        end)
    end)
end

-- Windows virtual-key codes, used if the executor has keypress/keyrelease
local VIRTUAL_KEYS = {
    [Enum.KeyCode.E] = 0x45,
    [Enum.KeyCode.One] = 0x31,
}

local stopChestMacro -- forward declaration for mutual exclusion
local chestMacroRunning = false
local chestMacroToken = 0

local macroRunning = false
local macroToken = 0           -- changes every start, so an old loop can never keep running
local macroKeyWarned = false

local function macroActive(token)
    return macroRunning and macroToken == token
end

-- Scheduler-clock wait that stops early if the macro is switched off; Heartbeat can stall when gameplay is paused.
local function macroWait(seconds, token)
    local deadline = os.clock() + math.max(0, seconds)
    while os.clock() < deadline and macroActive(token) do
        task.wait(math.min(0.05, deadline - os.clock()))
    end
end

-- Presses and releases a key. Returns true if a method worked.
local function pressKey(keyCode)
    -- Let go of any text box so the key isn't typed into it
    local focused = UserInputService:GetFocusedTextBox()
    if focused then
        pcall(function()
            focused:ReleaseFocus()
        end)
    end

    -- Method 1: VirtualInputManager
    if VirtualInputManager then
        local ok = pcall(function()
            VirtualInputManager:SendKeyEvent(true, keyCode, false, game)
            task.wait(0.03)
            VirtualInputManager:SendKeyEvent(false, keyCode, false, game)
        end)

        if ok then
            return true
        end
    end

    -- Method 2: the executor's own keypress / keyrelease
    local virtualKey = VIRTUAL_KEYS[keyCode]
    if virtualKey and type(keypress) == "function" and type(keyrelease) == "function" then
        local ok = pcall(function()
            keypress(virtualKey)
            task.wait(0.03)
            keyrelease(virtualKey)
        end)

        if ok then
            return true
        end
    end

    if not macroKeyWarned then
        macroKeyWarned = true
        warn("[Position Manager] Couldn't simulate key presses with this executor.")
    end

    return false
end

local function stopMacro(message)
    macroRunning = false
    MacroButton.Text = "MACRO: OFF  [V]"
    MacroButton.BackgroundColor3 = MACRO_OFF_COLOR

    if message then
        Status.Text = message
    end
end

-- Your ping in seconds (0 if it can't be read)
local function networkPingSeconds()
    local ok, ping = pcall(function()
        return Player:GetNetworkPing()
    end)

    return ok and tonumber(ping) or 0
end

-- How long to stay put so the SERVER has caught up with you: at least `minimum`, and
-- longer if your ping is high. The server only learns where you are, and that you
-- pressed E / 1, after a network delay - leave too early and it never sees the quest
-- being accepted. This does not depend on the speed slider.
local function settleTime(minimum)
    return math.max(minimum, networkPingSeconds() * 3 + 0.05)
end

-- Fast-resume pacing: the slider is the normal pace. Do not impose a ping-based
-- minimum on every location; only use a tiny post-teleport settle window.
local function adaptiveStepDelay(speed, extraMinimum)
    return math.max(1 / math.max(1, speed), extraMinimum or 0)
end

local function adaptiveAfterTeleport()
    -- Small fixed settle window, independent of ping, to avoid throttling every hop.
    task.wait(0.06)
end

-- Like teleportTo, but it can never get stuck: if you're dead, respawning, or your
-- character isn't there yet, the macro waits (and says so) until it is - or until the
-- macro is switched off. (teleportTo waits on the character with no way out.)
local function macroTeleport(index, token)
    local entry = savedPositions[index]
    local cf = entry and deserializeCFrame(entry.cframe)
    if not cf then return end

    while macroActive(token) do
        local character = Player.Character
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")

        if root and humanoid and humanoid.Health > 0 then
            applySavedCFrame(character, root, cf)
            return
        end

        Status.Text = "Macro: waiting for your character..."
        task.wait(0.05)
    end
end

-- Resolve the exact "Chest" folder. The normal macro deliberately excludes every
-- location assigned to this folder; unfiled and all other folders remain eligible.
local function getChestFolder()
    for _, folder in ipairs(folders) do
        if trim(folder.name):lower() == "chest" then
            return folder
        end
    end
    return nil
end

local function getNormalMacroIndices()
    local indices = {}
    local chestFolder = getChestFolder()
    for index, entry in ipairs(savedPositions) do
        if not chestFolder or entry.folder ~= chestFolder.id then
            table.insert(indices, index)
        end
    end
    return indices
end

local function getChestMacroIndices()
    local indices = {}
    local chestFolder = getChestFolder()
    if not chestFolder then
        return indices
    end
    for index, entry in ipairs(savedPositions) do
        if entry.folder == chestFolder.id then
            table.insert(indices, index)
        end
    end
    return indices
end

-- Detect the active contract tracker from visible PlayerGui text. The board's
-- numbered options do not contain progress counters; the active tracker normally
-- includes a title beginning "Travel to" and an objective with (0/1).
local function getActiveTravelContractText()
    local playerGui = Player:FindFirstChildOfClass("PlayerGui")
    if not playerGui then return nil end

    local titleText = nil
    local hasProgress = false
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") then
            if obj.Visible and obj.Text and obj.Text ~= "" then
                local txt = obj.Text
                if string.match(txt, "^%s*Travel%s+to%s+") then
                    titleText = txt
                end
                if string.match(txt, "%(%s*%d+%s*/%s*%d+%s*%)") then
                    hasProgress = true
                end
            end
        end
    end
    if titleText and hasProgress then return titleText end
    return nil
end

local function acceptFirstTravelContract(token)
    -- Repeatedly issue the intended E -> 1 sequence until the tracker confirms
    -- an active Travel-to contract. A finite guard prevents a broken/unreadable UI
    -- from trapping the macro forever; user can restart after inspecting status.
    local MAX_ACCEPT_ATTEMPTS = 12
    for attempt = 1, MAX_ACCEPT_ATTEMPTS do
        if not macroActive(token) then return false, false end

        local before = getActiveTravelContractText()
        local eOk = pressKey(Enum.KeyCode.E)
        macroWait(MACRO_E_TO_1_DELAY, token)
        if not macroActive(token) then return false, eOk end
        local oneOk = pressKey(Enum.KeyCode.One)
        macroWait(0.45, token)
        if not macroActive(token) then return false, eOk and oneOk end

        local after = getActiveTravelContractText()
        if after and (not before or after ~= before) then
            return true, eOk and oneOk
        end
        -- If an active tracker was already present and is unchanged, don't assume
        -- success: repeat the selection sequence after a brief recovery interval.
        Status.Text = "Macro: waiting for contract confirmation (attempt " .. attempt .. "/" .. MAX_ACCEPT_ATTEMPTS .. ")"
        macroWait(0.25, token)
    end
    Status.Text = "Macro: contract UI not confirmed; stopping this round safely."
    return false, false
end

local function runMacroRound(token, round)
    -- 0) We just teleported back to the board: wait until the server knows we're here
    --    before pressing E (otherwise it can still think we're at the last stop and
    --    ignore E). Fixed time, so a high speed setting can't shorten it.
    if round > 1 then
        macroWait(MACRO_ARRIVE_DELAY, token)
        if not macroActive(token) then return end
    else
        -- First arrival is especially prone to a transient pause after starting/tping.
        -- Give the character/server a brief settle window without changing the slider pace.
        macroWait(0.35, token)
        if not macroActive(token) then return end
    end

    -- 1) Repeat E -> 1 until the active Travel-to contract tracker changes/appears.
    local accepted, keysOk = acceptFirstTravelContract(token)
    if not accepted or not macroActive(token) then return end

    -- Stay at the board until the server has had time to process E and 1 - leaving
    -- straight away can make it see you far from the board and reject the quest.
    macroWait(settleTime(MACRO_LEAVE_DELAY), token)
    if not macroActive(token) then return end

    local suffix = keysOk and "" or "  (keys not sent)"

    -- 2) visit every non-Chest location, in saved-list order
    local indices = getNormalMacroIndices()
    for i, savedIndex in ipairs(indices) do
        if not macroActive(token) then return end

        macroTeleport(savedIndex, token)
        adaptiveAfterTeleport()
        Status.Text = "Macro round " .. round .. " - stop " .. i .. "/" .. #indices .. suffix

        macroWait(adaptiveStepDelay(macroSpeed), token)
    end

    -- 3) return to the first eligible non-Chest location
    if macroActive(token) and #indices > 0 then
        macroTeleport(indices[math.min(MACRO_RETURN_INDEX, #indices)], token)
        adaptiveAfterTeleport()
        macroWait(adaptiveStepDelay(macroSpeed), token)
    end
end

local function startMacro()
    local eligible = getNormalMacroIndices()
    if #eligible == 0 then
        Status.Text = "Macro: no non-Chest locations available."
        return
    end

    macroRunning = true
    macroToken += 1
    local token = macroToken

    MacroButton.Text = "MACRO: ON  [V]"
    MacroButton.BackgroundColor3 = MACRO_ON_COLOR

    task.spawn(function()
        local round = 0

        while macroActive(token) do
            if #getNormalMacroIndices() == 0 then
                stopMacro("Macro stopped - no non-Chest locations.")
                break
            end

            round += 1

            -- If anything goes wrong inside a round, say what, and carry on with the next
            -- one instead of the macro silently dying while the button still says ON.
            local ok, err = pcall(runMacroRound, token, round)

            if not ok then
                warn("[Position Manager] Macro error: " .. tostring(err))
                Status.Text = "Macro error (carrying on): " .. tostring(err)
                macroWait(1, token)
            end

            -- Always yield at least one frame so the loop can never freeze the game
            if macroActive(token) then
                task.wait(0.02)
            end
        end
    end)
end

local function toggleMacro()
    if macroRunning then
        stopMacro("Macro stopped.")
    else
        if chestMacroRunning and stopChestMacro then
            stopChestMacro("Chest macro stopped; starting regular macro.")
        end
        startMacro()
    end
end

MacroButton.MouseButton1Click:Connect(toggleMacro)

-- Chest-only macro: repeatedly cycle Chest-folder locations and press E at each.
-- It is independent from the regular macro and mutually stops the regular macro.
stopChestMacro = function(message)
    chestMacroRunning = false
    ChestMacroButton.Text = "CHEST MACRO: OFF  [B]"
    ChestMacroButton.BackgroundColor3 = Color3.fromRGB(125, 85, 45)
    if message then Status.Text = message end
end

-- Restore the saved camera-relative view for Chest-folder points. Bind after the
-- default camera priority so Roblox's camera update doesn't immediately overwrite it.
local chestCameraRestoreSerial = 0
local function restoreChestCamera(entry, root)
    local relative = entry and deserializeCFrame(entry.cameraRelative)
    local camera = workspace.CurrentCamera
    if not relative or not camera or not root then
        return false
    end

    chestCameraRestoreSerial += 1
    local serial = chestCameraRestoreSerial
    local bindName = "PositionManagerChestCamera_" .. tostring(serial)
    local started = os.clock()
    local duration = 0.35

    pcall(function()
        RunService:BindToRenderStep(bindName, Enum.RenderPriority.Camera.Value + 1, function()
            if serial ~= chestCameraRestoreSerial or os.clock() - started >= duration then
                pcall(function() RunService:UnbindFromRenderStep(bindName) end)
                return
            end
            local currentCamera = workspace.CurrentCamera
            local currentRoot = getRoot()
            if currentCamera and currentRoot then
                currentCamera.CFrame = currentRoot.CFrame * relative
                currentCamera.Focus = CFrame.new(currentRoot.Position)
            end
        end)
    end)

    task.delay(duration + 0.05, function()
        pcall(function() RunService:UnbindFromRenderStep(bindName) end)
    end)
    return true
end

local function startChestMacro()
    local indices = getChestMacroIndices()
    if #indices == 0 then
        Status.Text = 'Chest Macro: create a folder named "Chest" and put locations in it.'
        return
    end

    if macroRunning then
        stopMacro("Regular macro stopped; starting Chest macro.")
    end

    chestMacroRunning = true
    chestMacroToken += 1
    local token = chestMacroToken
    ChestMacroButton.Text = "CHEST MACRO: ON  [B]"
    ChestMacroButton.BackgroundColor3 = Color3.fromRGB(45, 150, 95)

    task.spawn(function()
        while chestMacroRunning and chestMacroToken == token do
            local current = getChestMacroIndices()
            if #current == 0 then
                stopChestMacro('Chest Macro stopped: no locations remain in "Chest".')
                break
            end

            for n, savedIndex in ipairs(current) do
                if not chestMacroRunning or chestMacroToken ~= token then break end
                local entry = savedPositions[savedIndex]
                local cf = entry and deserializeCFrame(entry.cframe)
                local character = Player.Character
                local root = character and character:FindFirstChild("HumanoidRootPart")
                if cf and root then
                    applySavedCFrame(character, root, cf)
                    restoreChestCamera(entry, root)
                else
                    Status.Text = "Chest Macro: character/location unavailable."
                end
                if not chestMacroRunning or chestMacroToken ~= token then break end

                adaptiveAfterTeleport()
                if not chestMacroRunning or chestMacroToken ~= token then break end

                -- Send a short E burst at this saved chest point. The speed slider
                -- controls the repeat interval; burst duration is capped to keep the
                -- loop responsive and prevent indefinite key spam at one location.
                local burstDuration = 0.60
                local keyInterval = 1 / math.max(1, chestMacroSpeed)
                local burstDeadline = os.clock() + burstDuration
                local sentAny = false
                while os.clock() < burstDeadline
                    and chestMacroRunning and chestMacroToken == token do
                    local sent = pressKey(Enum.KeyCode.E)
                    sentAny = sentAny or sent
                    local keyDeadline = os.clock() + keyInterval
                    while os.clock() < keyDeadline
                        and os.clock() < burstDeadline
                        and chestMacroRunning and chestMacroToken == token do
                        task.wait(math.min(0.02, keyDeadline - os.clock(), burstDeadline - os.clock()))
                    end
                end

                Status.Text = "Chest Macro - " .. n .. "/" .. #current
                    .. (sentAny and " (E burst)" or " (E key not sent)")
                -- Brief pause between chest points; independent of the E repeat rate.
                local deadline = os.clock() + 0.08
                while os.clock() < deadline and chestMacroRunning and chestMacroToken == token do
                    task.wait(math.min(0.02, deadline - os.clock()))
                end
            end

            -- task.wait keeps this loop scheduler-driven instead of relying on Heartbeat,
            -- which may stall in games that freeze their simulation during board/UI pauses.
            task.wait(0.02)
        end
    end)
end

local function toggleChestMacro()
    if chestMacroRunning then
        stopChestMacro("Chest Macro stopped.")
    else
        startChestMacro()
    end
end

ChestMacroButton.MouseButton1Click:Connect(toggleChestMacro)

FlyButton.MouseButton1Click:Connect(function()
    toggleFly()
    FlyButton.Text = flying and "FLY: ON  [X]" or "FLY: OFF  [X]"
end)

NoclipButton.MouseButton1Click:Connect(function()
    toggleNoclip()
    NoclipButton.Text = noclip and "NOCLIP: ON  [C]" or "NOCLIP: OFF  [C]"
end)

--// KEYBINDS
UserInputService.InputBegan:Connect(function(input, processed)
    if processed then return end
    if sharedEnv.PositionManagerInstance ~= INSTANCE then return end -- an older copy: ignore

    if input.KeyCode == Enum.KeyCode.X then
        toggleFly()
        FlyButton.Text = flying and "FLY: ON  [X]" or "FLY: OFF  [X]"

    elseif input.KeyCode == Enum.KeyCode.C then
        toggleNoclip()
        NoclipButton.Text = noclip and "NOCLIP: ON  [C]" or "NOCLIP: OFF  [C]"

    elseif input.KeyCode == Enum.KeyCode.V then
        toggleMacro()
    elseif input.KeyCode == Enum.KeyCode.B then
        toggleChestMacro()
    end
end)

--// RESPAWN HANDLING
Player.CharacterAdded:Connect(function()
    stopFly()

    if noclip then
        task.wait(0.5)
        setNoclip(true)
    end

    FlyButton.Text = "FLY: OFF  [X]"
end)

--// INITIALISE
-- Merge any saves carried inside the script itself (see EMBEDDED_SAVES at the top)
local embeddedNote = nil

if trim(EMBEDDED_SAVES) ~= "" then
    local locationsAdded, foldersAddedOrError = importText(EMBEDDED_SAVES)

    if not locationsAdded then
        embeddedNote = "EMBEDDED_SAVES couldn't be read: " .. tostring(foldersAddedOrError)
    elseif locationsAdded > 0 or foldersAddedOrError > 0 then
        embeddedNote = "Merged " .. locationsAdded .. " location(s) and " .. foldersAddedOrError .. " folder(s) carried in the script."
    end
end

refreshList()

if embeddedNote then
    Status.Text = embeddedNote
elseif fileSupported then
    Status.Text = "Loaded " .. #savedPositions .. " location(s), " .. #folders .. " folder(s)."
else
    Status.Text = "Delta file functions unavailable."
end

print("[Position Manager V8] Loaded successfully.")
print("[Position Manager V8] Saved positions:", #savedPositions, "| Folders:", #folders)

-- Lets a newer copy of this script tidy this one away (see ONE COPY AT A TIME above)
sharedEnv.PositionManagerCleanup = function()
    sharedEnv.PositionManagerInstance = nil
    pcall(stopMacro)
    pcall(stopChestMacro)
    pcall(stopFly)
    pcall(setNoclip, false)
    pcall(function()
        ScreenGui:Destroy()
    end)
end

-- Started fine: remove the "starting..." badge
if StartupGui then
    pcall(function()
        StartupGui:Destroy()
    end)
    StartupGui = nil
end

end, function(problem)
    return debug.traceback(tostring(problem), 2)
end)

if not startupOk then
    warn("[Position Manager] FAILED TO START:\n" .. tostring(startupError))
    showStartup("Position Manager failed to start:\n" .. tostring(startupError), true)
end