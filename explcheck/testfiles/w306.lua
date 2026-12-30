local sort_issues = require("explcheck-issues").sort_issues
local utils = require("explcheck-utils")

local filename = "w306.tex"

local options, state, issues, results
local expected_line_numbers, expected_contexts

options = {
  expl3_detection_strategy = "always",
  stop_after = "syntactic analysis",
}
state = table.unpack(utils.process_files({filename}, options))
issues = state.issues

assert(#issues.errors == 0)
assert(#issues.warnings == 0)

options = {
  expl3_detection_strategy = "always",
  stop_after = "syntactic analysis",
  latex3_definitions_max_added_date = "2024-12-08",
}
state = table.unpack(utils.process_files({filename}, options))
issues = state.issues

assert(#issues.errors == 0)
assert(#issues.warnings == 0)

options = {
  expl3_detection_strategy = "always",
  stop_after = "syntactic analysis",
  latex3_definitions_max_added_date = "2024-12-07",
}
state = table.unpack(utils.process_files({filename}, options))
issues, results = state.issues, state.results

expected_line_numbers = {2, 9}
expected_contexts = {"{ tl_if_regex_match:nnTF } (2024-12-08 > 2024-12-07)", "{ tl_if_regex_match:nnTF } (2024-12-08 > 2024-12-07)"}
assert(#issues.errors == 0)
assert(#issues.warnings == #expected_line_numbers)
for index, warning in ipairs(sort_issues(issues.warnings)) do
  assert(warning[1] == "w306")
  assert(warning[2] == 'LaTeX3 command too recent')
  local byte_range = warning[3]
  local start_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:start())
  local end_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:stop())
  assert(start_line_number == expected_line_numbers[index])
  assert(end_line_number == expected_line_numbers[index])
  assert(warning[4] == expected_contexts[index])
end

options = {
  expl3_detection_strategy = "always",
  stop_after = "syntactic analysis",
  latex3_definitions_max_added_date = "2020-08-20",
}
state = table.unpack(utils.process_files({filename}, options))
issues, results = state.issues, state.results

expected_line_numbers = {2, 9}
expected_contexts = {"{ tl_if_regex_match:nnTF } (2024-12-08 > 2020-08-20)", "{ tl_if_regex_match:nnTF } (2024-12-08 > 2020-08-20)"}
assert(#issues.errors == 0)
assert(#issues.warnings == #expected_line_numbers)
for index, warning in ipairs(sort_issues(issues.warnings)) do
  assert(warning[1] == "w306")
  assert(warning[2] == 'LaTeX3 command too recent')
  local byte_range = warning[3]
  local start_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:start())
  local end_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:stop())
  assert(start_line_number == expected_line_numbers[index])
  assert(end_line_number == expected_line_numbers[index])
  assert(warning[4] == expected_contexts[index])
end

options = {
  expl3_detection_strategy = "always",
  stop_after = "syntactic analysis",
  latex3_definitions_max_added_date = "2020-08-19",
}
state = table.unpack(utils.process_files({filename}, options))
issues, results = state.issues, state.results

expected_line_numbers = {2, 9, 17, 20}
expected_contexts = {
  "{ tl_if_regex_match:nnTF } (2024-12-08 > 2020-08-19)",
  "{ tl_if_regex_match:nnTF } (2024-12-08 > 2020-08-19)",
  "{ c_sys_engine_format_str } (2020-08-20 > 2020-08-19)",
  "{ c_sys_engine_format_str } (2020-08-20 > 2020-08-19)",
}
assert(#issues.errors == 0)
assert(#issues.warnings == #expected_line_numbers)
for index, warning in ipairs(sort_issues(issues.warnings)) do
  assert(warning[1] == "w306")
  assert(warning[2] == 'LaTeX3 command too recent')
  local byte_range = warning[3]
  local start_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:start())
  local end_line_number = utils.convert_byte_to_line_and_column(results.line_starting_byte_numbers, byte_range:stop())
  assert(start_line_number == expected_line_numbers[index])
  assert(end_line_number == expected_line_numbers[index])
  assert(warning[4] == expected_contexts[index])
end
