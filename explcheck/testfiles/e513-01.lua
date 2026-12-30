local sort_issues = require("explcheck-issues").sort_issues
local utils = require("explcheck-utils")

local filename = "e513-01.tex"
local options = {
  expl3_detection_strategy = "always",
  stop_after = "flow analysis",
  stop_early_when_confused = false,
}
local state = table.unpack(utils.process_files({filename}, options))
local issues, results = state.issues, state.results

assert(#issues.errors == 4)
assert(#issues.warnings == 0)

local expected_line_numbers = {{1, 4}, {1, 4}, {1, 4}, {1, 4}}
local expected_contexts = {
  [[\example_no_return_value:F]],
  [[\example_no_return_value:T]],
  [[\example_no_return_value:TF]],
  [[\example_no_return_value_p:]],
}
for index, err in ipairs(sort_issues(issues.errors)) do
  assert(err[1] == "e513")
  assert(err[2] == "conditional function with no return value")
  local byte_range = err[3]
  local start_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:start())
  local end_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:stop())
  assert(start_line_number == expected_line_numbers[index][1])
  assert(end_line_number == expected_line_numbers[index][2])
  assert(err[4] == expected_contexts[index])
end
