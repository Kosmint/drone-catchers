--!strict
-- PanelClose: station panels close only via X, Esc or gamepad B (never by
-- clicking the dimmed backdrop). bind() wires Esc / B to `close` for as long as
-- the trove lives.
-- Esc (#725): Roblox keeps Escape for its own menu, so InputBegan gets it with
-- gameProcessed = true and never reaches the check below. Esc works through the
-- menu instead: when the Roblox menu opens, the panel closes behind it.
local GuiService = game:GetService("GuiService")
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
	trove:Connect(GuiService.MenuOpened, function()
		close()
	end)
end

return PanelClose
