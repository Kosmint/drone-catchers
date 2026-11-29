--!strict
-- PanelClose: station panels close only via X, Esc or gamepad B (never by
-- clicking the dimmed backdrop). bind() wires Esc / B to `close` for as long as
-- the trove lives.
local UserInputService = game:GetService("UserInputService")

local PanelClose = {}

function PanelClose.bind(trove: any, close: () -> ())
	trove:Connect(UserInputService.InputBegan, function(input: InputObject, gameProcessed: boolean)
		if gameProcessed then
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.ButtonB then
			close()
		end
	end)
end

return PanelClose
