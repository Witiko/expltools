local utils = require("explcheck-utils")

local filename = "tf-branches-unrecognized-arguments.tex"
local options = {
  expl3_detection_strategy = "always",
  stop_after = "flow analysis",
  stop_early_when_confused = false,
}
local state = table.unpack(utils.process_files({filename}, options))
local issues = state.issues

assert(#issues.errors == 0)
assert(#issues.warnings == 0)
