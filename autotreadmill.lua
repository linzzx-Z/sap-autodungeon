local Players = game:GetService("Players")
local VIM = game:GetService("VirtualInputManager")
local UIS = game:GetService("UserInputService")

local player = Players.LocalPlayer
local pg = player:WaitForChild("PlayerGui")

local OFFSET_Y = 25    -- geser titik klik (piksel, positif = turun)
local TAP_DELAY = 0.5  -- detik antar tap

local enabled = false

-- ===== GUI =====
local gui = Instance.new("ScreenGui")
gui.Name = "AutoTapToggle"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 999
gui.Parent = (gethui and gethui()) or pg

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(110, 40)
frame.Position = UDim2.new(0, 20, 0.5, 0)
frame.BackgroundColor3 = Color3.fromRGB(25, 25, 30)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

local btn = Instance.new("TextButton")
btn.Size = UDim2.new(1, -8, 1, -8)
btn.Position = UDim2.fromOffset(4, 4)
btn.BackgroundColor3 = Color3.fromRGB(190, 55, 55)
btn.TextColor3 = Color3.new(1, 1, 1)
btn.Font = Enum.Font.GothamBold
btn.TextSize = 14
btn.Text = "Auto Tap: OFF"
btn.AutoButtonColor = false
btn.Parent = frame
Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 6)

local function render()
    btn.Text = enabled and "Auto Tap: ON" or "Auto Tap: OFF"
    btn.BackgroundColor3 = enabled and Color3.fromRGB(45, 160, 80) or Color3.fromRGB(190, 55, 55)
end

-- Geser dengan menyeret, tekan tanpa menyeret untuk ON/OFF
local dragging, dragStart, startPos, moved = false, nil, nil, false

btn.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging, moved = true, false
        dragStart, startPos = input.Position, frame.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
                if not moved then
                    enabled = not enabled
                    render()
                end
            end
        end)
    end
end)

UIS.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
        local d = input.Position - dragStart
        if d.Magnitude > 6 then moved = true end
        if moved then
            frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end
end)

-- ===== Auto tap =====
local function getDetector()
    local boost = pg:FindFirstChild("TAPTreadmillBoost", true)
    return boost and boost:FindFirstChild("Detector", true)
end

task.spawn(function()
    while true do
        if enabled then
            local det = getDetector()
            if det then
                local sg = det:FindFirstAncestorOfClass("ScreenGui")
                local cam = workspace.CurrentCamera
                local inset = 0
                if sg and not sg.IgnoreGuiInset and cam then
                    inset = math.max(0, cam.ViewportSize.Y - sg.AbsoluteSize.Y)
                end

                local p = det.AbsolutePosition + det.AbsoluteSize / 2
                local x, y = p.X, p.Y + inset + OFFSET_Y

                pcall(function()
                    VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
                    VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
                end)
                pcall(function()
                    VIM:SendTouchEvent(1, 0, x, y)
                    VIM:SendTouchEvent(1, 2, x, y)
                end)
            end
        end
        task.wait(TAP_DELAY)
    end
end)
