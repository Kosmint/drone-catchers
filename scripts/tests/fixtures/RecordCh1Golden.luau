--!strict
-- Records scripts/tests/fixtures/ch1-golden.json (see scripts/tests/lib/Ch1Golden.luau).
-- Run from the repo root of the commit to record:  lune run scripts/tests/fixtures/RecordCh1Golden.luau

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local MockShared = require("../lib/MockShared")
local Ch1Golden = require("../lib/Ch1Golden")

local data = Ch1Golden.record(MockShared.create())
fs.writeFile("scripts/tests/fixtures/ch1-golden.json", serde.encode("json", data, true) .. "\n")
print("wrote scripts/tests/fixtures/ch1-golden.json")
