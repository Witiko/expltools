local sort_issues = require("explcheck-issues").sort_issues
local utils = require("explcheck-utils")

local filename = "e513-02.tex"
local options = {
  expl3_detection_strategy = "always",
  stop_after = "flow analysis",
  stop_early_when_confused = false,
}
local state = table.unpack(utils.process_files({filename}, options))
local issues, results = state.issues, state.results

assert(#issues.errors == 0)
assert(#issues.warnings == 0)
