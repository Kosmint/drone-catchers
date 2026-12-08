--!strict
-- Pure text for the tutorial's PC beam hint (#749): friendly key names, mouse bindings dropped
-- (the left mouse button is always named), never an enum name for an unknown key.
local BeamHintText = {}

local NAMES: { [string]: string } = {
	Space = "Space",
	LeftShift = "Shift",
	RightShift = "Shift",
	LeftControl = "Ctrl",
	RightControl = "Ctrl",
	LeftAlt = "Alt",
	RightAlt = "Alt",
	Return = "Enter",
	Tab = "Tab",
}

-- friendly name of a KeyCode name, or nil when it is not a keyboard key worth showing
function BeamHintText.keyName(code: string): string?
	if NAMES[code] then
		return NAMES[code]
	end
	if #code == 1 and string.match(code, "^%a$") then
		return code
	end
	return nil
end

-- "Hold Space or the left mouse button on 3 creatures to catch them."
function BeamHintText.pcHint(codes: { string }, goal: number): string
	local names: { string } = {}
	for _, code in codes do
		local n = BeamHintText.keyName(code)
		if n and not table.find(names, n) then
			table.insert(names, n)
		end
	end
	table.insert(names, "the left mouse button")
	return `Hold {table.concat(names, " or ")} on {goal} creatures to catch them.`
end

return BeamHintText
