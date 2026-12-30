-- The flow analysis step of static analysis determines additional emergent properties of the code.
--
local empty_iterator = require("explcheck-utils").empty_iterator
local get_option = require("explcheck-config").get_option
local ranges = require("explcheck-ranges")
local lexical_analysis = require("explcheck-lexical-analysis")
local syntactic_analysis = require("explcheck-syntactic-analysis")
local semantic_analysis = require("explcheck-semantic-analysis")
local make_shallow_copy = require("explcheck-utils").make_shallow_copy
local parsers = require("explcheck-parsers")

local format_csname = lexical_analysis.format_csname
local get_token_range_to_byte_range = lexical_analysis.get_token_range_to_byte_range

local expansion_context_types = syntactic_analysis.expansion_context_types
local return_value_types = syntactic_analysis.return_value_types
local segment_subtypes = syntactic_analysis.segment_subtypes
local get_call_range_to_token_range = syntactic_analysis.get_call_range_to_token_range

local _determine_expandability = semantic_analysis.determine_expandability
local format_expandability_reason = semantic_analysis.format_expandability_reason
local _get_function_calls = semantic_analysis.get_function_calls
local _get_function_definitions = semantic_analysis.get_function_definitions
local get_all_tf_branches = semantic_analysis.get_all_tf_branches
local get_all_tf_branches_for = semantic_analysis.get_all_tf_branches_for
local may_return_outside_tf_branches = semantic_analysis.may_return_outside_tf_branches
local name_types = semantic_analysis.name_types
local statement_types = semantic_analysis.statement_types
local statement_subtypes = semantic_analysis.statement_subtypes

local BOOLEAN_EXPRESSION = syntactic_analysis.segment_types.BOOLEAN_EXPRESSION
local COMPARISON_CODE = syntactic_analysis.segment_types.COMPARISON_CODE
local PART = syntactic_analysis.segment_types.PART
local TF_TYPE_ARGUMENTS = syntactic_analysis.segment_types.TF_TYPE_ARGUMENTS
local REPLACEMENT_TEXT = semantic_analysis.segment_types.REPLACEMENT_TEXT

local T_TYPE_ARGUMENTS = segment_subtypes.TF_TYPE_ARGUMENTS.T_TYPE_ARGUMENTS
local F_TYPE_ARGUMENTS = segment_subtypes.TF_TYPE_ARGUMENTS.F_TYPE_ARGUMENTS

assert(BOOLEAN_EXPRESSION == expansion_context_types.BOOLEAN_EXPRESSION)

local TEXT = name_types.TEXT

local FUNCTION_CALL = statement_types.FUNCTION_CALL
local FUNCTION_DEFINITION = statement_types.FUNCTION_DEFINITION
local FUNCTION_UNDEFINITION = statement_types.FUNCTION_UNDEFINITION
local FUNCTION_VARIANT_DEFINITION = statement_types.FUNCTION_VARIANT_DEFINITION

local VARIABLE_DECLARATION = statement_types.VARIABLE_DECLARATION
local VARIABLE_DEFINITION = statement_types.VARIABLE_DEFINITION
local VARIABLE_USE = statement_types.VARIABLE_USE

local FUNCTION_DEFINITION_DIRECT = statement_subtypes.FUNCTION_DEFINITION.DIRECT
local FUNCTION_DEFINITION_INDIRECT = statement_subtypes.FUNCTION_DEFINITION.INDIRECT
local VARIABLE_DEFINITION_DIRECT = statement_subtypes.VARIABLE_DEFINITION.DIRECT
local VARIABLE_DEFINITION_INDIRECT = statement_subtypes.VARIABLE_DEFINITION.INDIRECT

local OTHER_TOKENS = statement_types.OTHER_TOKENS
local OTHER_TOKENS_COMPLEX = statement_subtypes.OTHER_TOKENS.COMPLEX

local statement_confidences = semantic_analysis.statement_confidences

local MAYBE = statement_confidences.MAYBE
local DEFINITELY = statement_confidences.DEFINITELY

local new_range = ranges.new_range
local range_flags = ranges.range_flags

local EXCLUSIVE = range_flags.EXCLUSIVE
local INCLUSIVE = range_flags.INCLUSIVE

local lpeg = require("lpeg")

local macro_statement_types = {
  FUNCTION_AND_VARIABLE_DEFINITIONS = "block of csname (un)definitions",
}

local FUNCTION_AND_VARIABLE_DEFINITIONS = macro_statement_types.FUNCTION_AND_VARIABLE_DEFINITIONS

local edge_categories = {
  STATIC = "static",
  DYNAMIC = "dynamic",
}

local STATIC = edge_categories.STATIC
local DYNAMIC = edge_categories.DYNAMIC

local TF_BRANCH = "T- or F-branch of conditional function"
local COMPARISON = "sorting comparison"

local edge_types = {
  CONDITION = "function condition",
  COMPARISON = COMPARISON,
  COMPARISON_RETURN = string.format("return from %s", COMPARISON),
  NEXT_CHUNK = "pair of successive chunks",
  NEXT_INTERESTING_STATEMENT = "pair of successive interesting statements",  -- Only used internally in `draw_dynamic_edges()`.
  NEXT_FILE = "potential insertion of another file from the current file group",
  TF_BRANCH = TF_BRANCH,
  TF_BRANCH_RETURN = string.format("return from %s", TF_BRANCH),
  FUNCTION_CALL = FUNCTION_CALL,
  FUNCTION_CALL_RETURN = string.format("%s return", FUNCTION_CALL),
  VARIABLE_USE = VARIABLE_USE,
  VARIABLE_USE_RETURN = string.format("%s return", VARIABLE_USE),
}

local CONDITION = edge_types.CONDITION
assert(COMPARISON == edge_types.COMPARISON)
local COMPARISON_RETURN = edge_types.COMPARISON_RETURN
local NEXT_CHUNK = edge_types.NEXT_CHUNK
local NEXT_INTERESTING_STATEMENT = edge_types.NEXT_INTERESTING_STATEMENT
local NEXT_FILE = edge_types.NEXT_FILE
assert(TF_BRANCH == edge_types.TF_BRANCH)
local TF_BRANCH_RETURN = edge_types.TF_BRANCH_RETURN
assert(FUNCTION_CALL == edge_types.FUNCTION_CALL)
local FUNCTION_CALL_RETURN = edge_types.FUNCTION_CALL_RETURN
assert(VARIABLE_USE == edge_types.VARIABLE_USE)
local VARIABLE_USE_RETURN = edge_types.VARIABLE_USE_RETURN

local edge_subtypes = {
  TF_BRANCH = {
    T_BRANCH = "(return from) T-branch of conditional function",
    F_BRANCH = "(return from) F-branch of conditional function",
  },
}

local T_BRANCH = edge_subtypes.TF_BRANCH.T_BRANCH
local F_BRANCH = edge_subtypes.TF_BRANCH.F_BRANCH

local reaching_definition_types = {
  REACHING_DECLARATION = "reaching csname declaration",
  REACHING_DEFINITION = "reaching csname definition",
}

local REACHING_DECLARATION = reaching_definition_types.REACHING_DECLARATION
local REACHING_DEFINITION = reaching_definition_types.REACHING_DEFINITION

-- Merge selected statements into macro-statements, a more useful form for the following analyses.
-- In the following, we will refer to statements and macro-statements interchangeably.
local function merge_statements(states, file_number, _)
  local state = states[file_number]

  local results = state.results

  for _, segment in ipairs(results.segments or {}) do
    -- Skip segment types that only contain calls, not statements.
    if segment.statements == nil then
      goto next_segment
    end
    local macro_statements, previous_macro_statement = {}, nil
    for _, statement in ipairs(segment.statements) do
      if (
            statement.type == FUNCTION_DEFINITION or
            statement.type == FUNCTION_UNDEFINITION or
            statement.type == FUNCTION_VARIANT_DEFINITION or
            statement.type == VARIABLE_DEFINITION
          ) then
        if previous_macro_statement == nil
            or previous_macro_statement.type ~= FUNCTION_AND_VARIABLE_DEFINITIONS then
          local macro_statement = {
            type = FUNCTION_AND_VARIABLE_DEFINITIONS,
            -- The following attributes are specific to the type.
            statements = {},
          }
          table.insert(macro_statements, macro_statement)
          previous_macro_statement = macro_statement
        end
        table.insert(previous_macro_statement.statements, statement)
      else
        table.insert(macro_statements, statement)
        previous_macro_statement = statement
      end
    end
    assert(#macro_statements <= #segment.statements)
    segment.macro_statements = macro_statements
    ::next_segment::
  end
end

-- Determine whether a statement is a macro-statement or not.
local function is_macro_statement(statement)
  if statement.statements ~= nil then
    assert(statement.call_range == nil)
    return true
  else
    assert(statement.call_range ~= nil)
    return false
  end
end

-- Resolve a chunk, a macro-statement number, and optionally a statement number to a (macro-)statement.
local function _get_statement(chunk, macro_statement_number, statement_number)
  local segment = chunk.segment
  assert(macro_statement_number >= chunk.statement_range:start())
  assert(macro_statement_number <= chunk.statement_range:stop())
  local macro_statement = segment.macro_statements[macro_statement_number]
  assert(macro_statement ~= nil)
  if statement_number == nil then
    return macro_statement
  else
    assert(is_macro_statement(macro_statement))
    assert(statement_number <= #macro_statement.statements)
    local statement = macro_statement.statements[statement_number]
    return statement
  end
end

-- Resolve a chunk and a statement number to a statement, with extra invariants checked.
local function get_statement(states, chunk, macro_statement_number, statement_number)
  assert(not states[chunk.segment.location.file_number].results.stopped_early)
  return _get_statement(chunk, macro_statement_number, statement_number)
end

-- Resolve a reaching definition or a from-/to-location of an edge to a statement.
local function get_statement_from_location(states, statement_location)
  local chunk = statement_location.chunk
  local macro_statement_number, statement_number
  if statement_location.macro_statement_number == nil then
    assert(statement_location.statement_number ~= nil)
    macro_statement_number = statement_location.statement_number
  else
    macro_statement_number, statement_number = statement_location.macro_statement_number, statement_location.statement_number
  end
  return get_statement(states, chunk, macro_statement_number, statement_number)
end

-- Get a text representation of a statement or a pseudo-statement "after" a chunk.
---@diagnostic disable-next-line:unused-function
local function format_statement(chunk, macro_statement_number, statement_number)
  local statement_text
  if macro_statement_number == chunk.statement_range:stop() + 1 then
    statement_text = string.format(
      "pseudo-statement #%d after a chunk",
      macro_statement_number
    )
  else
    local statement = _get_statement(chunk, macro_statement_number, statement_number)
    if statement_number == nil then
      statement_text = string.format(
        "statement #%d (%s) in a chunk",
        macro_statement_number,
        statement.subtype or statement.type
      )
    else
      statement_text = string.format(
        "statement #%d/#%d (%s) in a chunk",
        macro_statement_number,
        statement_number,
        statement.subtype or statement.type
      )
    end
  end
  local segment_text = string.format(
    'from segment "%s" at depth %d',
    chunk.segment.subtype or chunk.segment.type,
    chunk.segment.nesting_depth
  )
  return string.format("%s %s", statement_text, segment_text)
end

-- Get a text representation of an edge.
---@diagnostic disable-next-line:unused-function, unused-local
local function format_edge(edge)  -- luacheck: ignore
  return string.format(
    "%96s  -- %20s (confidence: %3.0f%%) -->  %s",
    format_statement(edge.from.chunk, edge.from.statement_number),
    edge.subtype or edge.type,
    edge.confidence * 100,
    format_statement(edge.to.chunk, edge.to.statement_number)
  )
end

-- Determine whether the semantic analysis step is too confused by the results
-- of the previous steps to run.
local function is_confused(pathname, results, options)
  local format_percentage = require("explcheck-format").format_percentage
  local evaluation = require("explcheck-evaluation")
  local count_tokens = evaluation.count_tokens
  local num_tokens = count_tokens(results)
  assert(num_tokens ~= nil)
  if num_tokens == 0 then
    return false
  end
  assert(num_tokens > 0)
  local count_well_understood_tokens = evaluation.count_well_understood_tokens
  local num_well_understood_tokens = count_well_understood_tokens(results)
  assert(num_well_understood_tokens ~= nil)
  local min_code_coverage = get_option('min_code_coverage', options, pathname)
  local code_coverage = num_well_understood_tokens / num_tokens
  if code_coverage < min_code_coverage then
    local reason = string.format(
      "the code coverage was too low (%s < %s)",
      format_percentage(100.0 * code_coverage),
      format_percentage(100.0 * min_code_coverage)
    )
    return true, reason
  end
  return false
end

-- Collect chunks of known statements.
local function collect_chunks(states, file_number, _)
  local state = states[file_number]

  local results = state.results

  for _, segment in ipairs(results.segments or {}) do
    -- Skip segment types that only contain calls, not statements.
    if segment.macro_statements == nil then
      goto next_segment
    end

    segment.chunks = {}
    local first_statement_number

    -- Record a chunk with a given range of known statements.
    local function record_chunk(last_statement_number, flags)
      if first_statement_number ~= nil then
        local chunk = {
          segment = segment,
          statement_range = new_range(first_statement_number, last_statement_number, flags, #segment.macro_statements),
        }
        table.insert(segment.chunks, chunk)
        first_statement_number = nil
      end
    end

    for statement_number, statement in ipairs(segment.macro_statements) do
      if statement.type == OTHER_TOKENS and statement.subtype == OTHER_TOKENS_COMPLEX then
        record_chunk(statement_number, EXCLUSIVE)
      elseif first_statement_number == nil then
        first_statement_number = statement_number
      end
    end
    record_chunk(#segment.macro_statements, INCLUSIVE)

    ::next_segment::
  end
end

-- Draw "static" edges between chunks withing a single file. A static edge is known without extra analysis.
local function draw_file_local_static_edges(states, file_number, _)
  local state = states[file_number]

  local results = state.results

  assert(results.edges == nil)
  results.edges = {}
  assert(results.edges[STATIC] == nil)
  results.edges[STATIC] = {}
  assert(results.static_tf_branch_edge_index == nil)
  results.static_tf_branch_edge_index = {}

  -- Record edges from skipping ahead to the following chunk in a code segment.
  for _, segment in ipairs(results.segments or {}) do
    local previous_chunk
    for _, chunk in ipairs(segment.chunks or {}) do
      if previous_chunk ~= nil then
        local from_statement_number = previous_chunk.statement_range:stop() + 1
        local to_statement_number = chunk.statement_range:start()
        local edge = {
          type = NEXT_CHUNK,
          from = {
            chunk = previous_chunk,
            statement_number = from_statement_number,
          },
          to = {
            chunk = chunk,
            statement_number = to_statement_number,
          },
          confidence = MAYBE,
        }
        table.insert(results.edges[STATIC], edge)
      end
      previous_chunk = chunk
    end
  end

  -- Record edges from skipping ahead to the following expl3 part.
  local previous_part
  for _, part in ipairs(results.segment_type_index and results.segment_type_index[PART] or {}) do
    if #part.chunks > 0 then
      results.last_part_with_chunks = part
      if previous_part == nil then
        results.first_part_with_chunks = part
      else
        local from_chunk = previous_part.chunks[#previous_part.chunks]
        local from_statement_number = from_chunk.statement_range:stop() + 1
        local to_chunk = part.chunks[1]
        local to_statement_number = to_chunk.statement_range:start()
        -- Determine whether the parts are immediately adjacent.
        local previous_outer_range = results.outer_expl_ranges[previous_part.location.part_number]
        local outer_range = results.outer_expl_ranges[part.location.part_number]
        assert(previous_outer_range:stop() < outer_range:start())
        local are_adjacent = previous_outer_range:stop() + 1 == outer_range:start()
        local edge_confidence = are_adjacent and DEFINITELY or MAYBE
        local edge = {
          type = NEXT_CHUNK,
          from = {
            chunk = from_chunk,
            statement_number = from_statement_number,
          },
          to = {
            chunk = to_chunk,
            statement_number = to_statement_number,
          },
          confidence = edge_confidence,
        }
        table.insert(results.edges[STATIC], edge)
      end
      previous_part = part
    end
  end

  -- Record edges from conditional functions to their conditions and branches and back, and from sorting functions to their
  -- comparison code and back.
  for _, from_segment in ipairs(results.segments or {}) do
    for _, from_chunk in ipairs(from_segment.chunks or {}) do
      for from_statement_number, from_statement in from_chunk.statement_range:enumerate(from_segment.macro_statements) do
        if is_macro_statement(from_statement) then
          -- Avoid edges between statements within a macro-statement, so that we can map macro-statements to vertices of
          -- the flow graph in the following analyses and ignore the nested statements.
          goto next_statement
        end
        for _, call in from_statement.call_range:enumerate(from_segment.calls) do
          -- For every call, collect all boolean expression, comparison code, and branch segments from its arguments.
          local boolean_expression_segments, comparison_code_segments, tf_branch_segments = {}, {}, {}
          for _, argument in ipairs(call.arguments or {}) do
            if argument.segment_number ~= nil then
              local to_segment = results.segments[argument.segment_number]
              if #to_segment.chunks > 0 then
                if to_segment.type == BOOLEAN_EXPRESSION then
                  table.insert(boolean_expression_segments, to_segment)
                elseif to_segment.type == COMPARISON_CODE then
                  table.insert(comparison_code_segments, to_segment)
                elseif to_segment.type == TF_TYPE_ARGUMENTS then
                  table.insert(tf_branch_segments, to_segment)
                end
              end
            end
          end
          -- A sorting function may invoke its comparison code zero or more times. Enter the comparison code from the
          -- sorting statement and return to the same statement so that (un)definitions in one comparison can reach subsequent
          -- comparisons and the statements following the sort. The implicit continuation also permits zero comparisons.
          for _, comparison_segment in ipairs(comparison_code_segments) do
            local comparison_edge_to_chunk = comparison_segment.chunks[1]
            local comparison_edge_to_statement_number = comparison_edge_to_chunk.statement_range:start()
            local comparison_edge = {
              type = COMPARISON,
              from = {
                chunk = from_chunk,
                statement_number = from_statement_number,
              },
              to = {
                chunk = comparison_edge_to_chunk,
                statement_number = comparison_edge_to_statement_number,
              },
              confidence = MAYBE,
            }
            local comparison_return_edge_from_chunk = comparison_segment.chunks[#comparison_segment.chunks]
            local comparison_return_edge_from_statement_number = comparison_return_edge_from_chunk.statement_range:stop() + 1
            local comparison_return_edge = {
              type = COMPARISON_RETURN,
              from = {
                chunk = comparison_return_edge_from_chunk,
                statement_number = comparison_return_edge_from_statement_number,
              },
              to = {
                chunk = from_chunk,
                statement_number = from_statement_number,
              },
              confidence = DEFINITELY,
            }
            table.insert(results.edges[STATIC], comparison_edge)
            table.insert(results.edges[STATIC], comparison_return_edge)
          end
          -- If we've found a single boolean expression and at least one branch, consider the boolean expression to be the
          -- condition of a conditional function and record an edge from the call's statement into the boolean expression segment.
          local condition_segment
          if #boolean_expression_segments == 1 and #tf_branch_segments > 0 then
            condition_segment = boolean_expression_segments[1]
            local condition_edge_to_chunk = condition_segment.chunks[1]
            local condition_edge_to_statement_number = condition_edge_to_chunk.statement_range:start()
            local condition_edge = {
              type = CONDITION,
              from = {
                chunk = from_chunk,
                statement_number = from_statement_number,
              },
              to = {
                chunk = condition_edge_to_chunk,
                statement_number = condition_edge_to_statement_number,
              },
              confidence = DEFINITELY,
            }
            table.insert(results.edges[STATIC], condition_edge)
          end
          -- If we've found any branches, record edges from the call's statement into the branch segments.
          for _, to_segment in ipairs(tf_branch_segments) do
            local edge_subtype
            if to_segment.subtype == T_TYPE_ARGUMENTS then
              edge_subtype = T_BRANCH
            elseif to_segment.subtype == F_TYPE_ARGUMENTS then
              edge_subtype = F_BRANCH
            else
              error('Unexpected segment subtype "' .. to_segment.subtype .. '"')
            end
            local branch_edge_from_chunk, branch_edge_from_statement_number
            if condition_segment ~= nil then
              -- If there is a condition, record the edge as originating from the end of the corresponding boolean expression
              -- segment.
              branch_edge_from_chunk = condition_segment.chunks[#condition_segment.chunks]
              branch_edge_from_statement_number = branch_edge_from_chunk.statement_range:stop() + 1
            else
              -- Otherwise, record the edge as originating from the call's statement.
              branch_edge_from_chunk = from_chunk
              branch_edge_from_statement_number = from_statement_number
            end
            local branch_edge_to_chunk = to_segment.chunks[1]
            local branch_edge_to_statement_number = branch_edge_to_chunk.statement_range:start()
            local branch_edge = {
              type = TF_BRANCH,
              from = {
                chunk = branch_edge_from_chunk,
                statement_number = branch_edge_from_statement_number,
              },
              to = {
                chunk = branch_edge_to_chunk,
                statement_number = branch_edge_to_statement_number,
              },
              confidence = DEFINITELY,
              -- The following attribute is specific to the type.
              subtype = edge_subtype,
            }
            local return_edge_from_chunk = to_segment.chunks[#to_segment.chunks]
            local return_edge_from_statement_number = return_edge_from_chunk.statement_range:stop() + 1
            local return_edge = {
              type = TF_BRANCH_RETURN,
              from = {
                chunk = return_edge_from_chunk,
                statement_number = return_edge_from_statement_number,
              },
              to = {
                chunk = from_chunk,
                statement_number = from_statement_number + 1,
              },
              confidence = DEFINITELY,
              -- The following attribute is specific to the type.
              subtype = edge_subtype,
            }
            -- The following attributes are specific to the type.
            table.insert(results.edges[STATIC], branch_edge)
            table.insert(results.edges[STATIC], return_edge)
            -- Index branches that bypass the replacement text, so that `draw_dynamic_edges()` can supersede them.
            -- Leave branches routed through a separately analyzed boolean expression intact.
            if condition_segment == nil then
              if results.static_tf_branch_edge_index[from_statement] == nil then
                results.static_tf_branch_edge_index[from_statement] = {}
              end
              assert(results.static_tf_branch_edge_index[from_statement][to_segment] == nil)
              results.static_tf_branch_edge_index[from_statement][to_segment] = {
                branch_edge = branch_edge,
                return_edge = return_edge,
              }
            end
          end
        end
        ::next_statement::
      end
    end
  end
end

-- Draw "static" edges between chunks between all files in a file group. A static edge is known without extra analysis.
local function draw_group_wide_static_edges(states, _, _)
  -- Draw static edges once between all files in the file group, not just individual files.
  if states.results.drew_static_edges ~= nil then
    return
  end
  states.results.drew_static_edges = true

  -- Record edges from potentially inputting a file from the file group after every other file from the file group.
  for file_number, state in ipairs(states) do
    if state.results.stopped_early then
      goto next_file
    end
    if state.results.last_part_with_chunks == nil then
      goto next_file
    end
    local from_segment = state.results.last_part_with_chunks
    local from_chunk = from_segment.chunks[#from_segment.chunks]
    assert(from_chunk ~= nil)
    local from_statement_number = from_chunk.statement_range:stop() + 1
    for other_file_number, other_state in ipairs(states) do
      if other_state.results.stopped_early then
        goto next_other_file
      end
      if file_number == other_file_number then
        goto next_other_file
      end
      if other_state.results.first_part_with_chunks == nil then
        goto next_other_file
      end
      local to_segment = other_state.results.first_part_with_chunks
      local to_chunk = to_segment.chunks[1]
      assert(to_chunk ~= nil)
      local to_statement_number = to_chunk.statement_range:start()
      local edge = {
        type = NEXT_FILE,
        from = {
          chunk = from_chunk,
          statement_number = from_statement_number,
        },
        to = {
          chunk = to_chunk,
          statement_number = to_statement_number,
        },
        confidence = MAYBE,
      }
      table.insert(state.results.edges[STATIC], edge)
      ::next_other_file::
    end
    ::next_file::
  end
end

-- Index an edge in an edge index.
local function __index_edge(reaching_definition_type, states, edge_index_name, index_key, edge)
  assert(not states[edge.from.chunk.segment.location.file_number].results.stopped_early)
  assert(not states[edge.to.chunk.segment.location.file_number].results.stopped_early)
  local edge_index = states.results.edge_indexes[reaching_definition_type][edge_index_name]
  local chunk, statement_number = edge[index_key].chunk, edge[index_key].statement_number
  if edge_index[chunk] == nil then
    edge_index[chunk] = {}
  end
  if edge_index[chunk][statement_number] == nil then
    edge_index[chunk][statement_number] = {}
  end
  table.insert(edge_index[chunk][statement_number], edge)
end

-- Check whether a function (variant) definition or a function call statement is "well-behaved".
-- A statement is well-behaved when we know its control sequence names precisely and not just as a probabilistic pattern.
local function is_well_behaved(statement)
  local result
  if statement.type == FUNCTION_CALL then
    result = statement.used_csname.type == TEXT
  elseif statement.type == FUNCTION_DEFINITION then
    result = statement.defined_csname.type == TEXT and (statement.maybe_used or statement.maybe_multiply_defined)
  elseif statement.type == FUNCTION_UNDEFINITION then
    result = statement.undefined_csname.type == TEXT and (statement.maybe_used or statement.maybe_multiply_defined)
  elseif statement.type == FUNCTION_VARIANT_DEFINITION then
    result = statement.defined_csname.type == TEXT and (statement.maybe_used or statement.maybe_multiply_defined)
  elseif statement.type == VARIABLE_DECLARATION then
    result = statement.declared_csname.type == TEXT and (statement.maybe_multiply_declared or statement.maybe_used)
  elseif statement.type == VARIABLE_DEFINITION then
    result = statement.defined_csname.type == TEXT and statement.maybe_used
  elseif statement.type == VARIABLE_USE then
    result = statement.used_csname.type == TEXT
  else
    error('Unexpected statement type "' .. statement.type .. '"')
  end
  return result
end

-- Check whether a statement is "interesting". A statement is interesting if it has the potential to consume or affect
-- the reaching definitions other than just passing along the definitions from the previous statement in the chunk.
local function _is_interesting(reaching_definition_type, states, chunk, macro_statement_number)
  -- Chunk boundaries are interesting.
  if macro_statement_number == chunk.statement_range:start() or macro_statement_number == chunk.statement_range:stop() + 1 then
    return true
  end
  -- (Pseudo-)statements with incoming or outgoing explicit edges are interesting.
  local edge_indexes = states.results.edge_indexes[reaching_definition_type]
  if edge_indexes.explicit_in[chunk] ~= nil and edge_indexes.explicit_in[chunk][macro_statement_number] ~= nil or
      edge_indexes.explicit_out[chunk] ~= nil and edge_indexes.explicit_out[chunk][macro_statement_number] ~= nil then
    return true
  end
  -- Well-behaved statements are interesting.
  local macro_statement = get_statement(states, chunk, macro_statement_number)
  if reaching_definition_type == REACHING_DECLARATION then
    if macro_statement.type == VARIABLE_DECLARATION and is_well_behaved(macro_statement) then
      return true
    end
  elseif reaching_definition_type == REACHING_DEFINITION then
    if (
          macro_statement.type == FUNCTION_CALL or
          macro_statement.type == VARIABLE_USE
        ) and is_well_behaved(macro_statement) then
      return true
    end
  end
  -- Macro-statements containing at least one interesting statement are interesting.
  local any_well_behaved_statements = false
  for _, statement in ipairs(macro_statement.statements or {macro_statement}) do
    assert(not is_macro_statement(statement))
    if reaching_definition_type == REACHING_DECLARATION then
      if (
            statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_DIRECT or
            statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_DIRECT
          ) and is_well_behaved(statement) then
        any_well_behaved_statements = true
        goto skip_remaining_statements
      end
    elseif reaching_definition_type == REACHING_DEFINITION then
      if (
            statement.type == FUNCTION_DEFINITION or
            statement.type == FUNCTION_UNDEFINITION or
            statement.type == FUNCTION_VARIANT_DEFINITION or
            statement.type == VARIABLE_DEFINITION
          ) and is_well_behaved(statement) then
        any_well_behaved_statements = true
        goto skip_remaining_statements
      end
    else
      error('Unexpected reaching definition type "' .. reaching_definition_type .. '"')
    end
  end
  ::skip_remaining_statements::
  if any_well_behaved_statements then
    return true
  end
  return false
end

-- Determine the reaching definitions from before the current statement.
local function get_incoming_reaching_definitions(reaching_definition_type, states, chunk, macro_statement_number)
  local reaching_definitions = states.results.reaching_definitions[reaching_definition_type]
  local incoming_definition_list, incoming_definition_index = {}, {}
  -- Count the already evaluated incoming edges and the reaching definitions on each of them. Even a predecessor with
  -- no reaching definitions contributes one fact, since its discovery affects the confidence of the other definitions.
  local num_incoming_facts = 0
  do
    local original_incoming_definition_list, original_incoming_definition_index = {}, {}
    local original_incoming_definition_edge_confidence_lists = {}
    local in_degree = 0
    local edge_indexes = states.results.edge_indexes[reaching_definition_type]
    for _, in_edge_index in ipairs({edge_indexes.explicit_in, edge_indexes.implicit_in}) do
      if in_edge_index[chunk] ~= nil and in_edge_index[chunk][macro_statement_number] ~= nil then
        for _, edge in ipairs(in_edge_index[chunk][macro_statement_number]) do
          if reaching_definitions.lists[edge.from.chunk] ~= nil and
              reaching_definitions.lists[edge.from.chunk][edge.from.statement_number] ~= nil then
            in_degree = in_degree + 1
            local reaching_definition_list = reaching_definitions.lists[edge.from.chunk][edge.from.statement_number]
            num_incoming_facts = num_incoming_facts + 1 + #reaching_definition_list
            for _, definition in ipairs(reaching_definition_list) do
              -- Record the different incoming definitions by their originating statements, together with the edge confidences.
              local statement = get_statement_from_location(states, definition)
              if original_incoming_definition_index[statement] == nil then
                table.insert(original_incoming_definition_list, definition)
                original_incoming_definition_index[statement] = #original_incoming_definition_list
                table.insert(original_incoming_definition_edge_confidence_lists, {})
                assert(#original_incoming_definition_edge_confidence_lists == #original_incoming_definition_list)
              end
              local definition_number = original_incoming_definition_index[statement]
              -- Keep the weakest confidence of a definition reaching the current statement along multiple edges.
              if definition.confidence < original_incoming_definition_list[definition_number].confidence then
                original_incoming_definition_list[definition_number] = definition
              end
              table.insert(original_incoming_definition_edge_confidence_lists[definition_number], edge.confidence)
            end
          end
        end
      end
    end
    for definition_number, definition in ipairs(original_incoming_definition_list) do
      local definition_edge_confidence_list = original_incoming_definition_edge_confidence_lists[definition_number]

      -- Determine the weakened confidence of a definition.
      local combined_edge_confidence
      if #definition_edge_confidence_list == in_degree then
        -- If a definition reaches all the incoming edges, use the maximum over the edge confidences as the combined edge
        -- confidence.
        combined_edge_confidence = math.max(table.unpack(definition_edge_confidence_list))
      else
        -- Otherwise, always use the combined edge confidence of `MAYBE`, regardless of the actual edge confidences.
        combined_edge_confidence = MAYBE
      end
      assert(combined_edge_confidence >= MAYBE)
      -- Weaken the definition confidence with the combined edge confidence.
      local updated_definition
      if combined_edge_confidence < definition.confidence then
        updated_definition = make_shallow_copy(definition)
        updated_definition.confidence = combined_edge_confidence
      else
        updated_definition = definition
      end
      table.insert(incoming_definition_list, updated_definition)
      if incoming_definition_index[updated_definition.csname] == nil then
        incoming_definition_index[updated_definition.csname] = {}
      end
      table.insert(incoming_definition_index[updated_definition.csname], #incoming_definition_list)
    end
  end
  return incoming_definition_list, incoming_definition_index, num_incoming_facts
end

-- Determine the declarations and definitions from the current statement.
local function get_current_reaching_definitions(
  reaching_definition_type,
  states,
  chunk,
  macro_statement_number,
  incoming_definition_list,
  incoming_definition_index,
  max_statement_number
)
  local current_definition_list, current_definition_index = {}, {}
  local invalidated_statement_index = {}

  -- Add a reaching definition to the current definition list and index.
  local function add_definition(definition)
    assert(definition.confidence >= MAYBE)
    table.insert(current_definition_list, definition)
    if current_definition_index[definition.csname] == nil then
      current_definition_index[definition.csname] = {}
    end
    table.insert(current_definition_index[definition.csname], #current_definition_list)
  end

  -- Invalidate definitions of the same control sequence names from before the current statement.
  local function invalidate_previous_definitions(statement, csname)
    if statement.confidence == DEFINITELY then
      for _, definition_list_and_index in ipairs({
            {incoming_definition_list, incoming_definition_index},
            {current_definition_list, current_definition_index},
          }) do
        local definition_list, definition_index = table.unpack(definition_list_and_index)
        for _, incoming_definition_number in ipairs(definition_index[csname] or {}) do
          local incoming_definition = definition_list[incoming_definition_number]
          assert(incoming_definition.csname == csname)
          local incoming_statement = get_statement_from_location(states, incoming_definition)
          if incoming_statement ~= statement and not invalidated_statement_index[incoming_statement] then
            invalidated_statement_index[incoming_statement] = true
          end
        end
      end
    end
    -- If we previously invalidated a definition that originates from the current statement but reached us from before the
    -- current statement due to a cycle in the flow-graph, undo the invalidation.
    invalidated_statement_index[statement] = false
  end

  if macro_statement_number <= chunk.statement_range:stop() then
    local macro_statement = get_statement(states, chunk, macro_statement_number)
    if reaching_definition_type == REACHING_DECLARATION and macro_statement.type == VARIABLE_DECLARATION
        and is_well_behaved(macro_statement) then
      local declared_csname = macro_statement.declared_csname
      assert(declared_csname.type == TEXT)
      local declaration = {
        csname = declared_csname.payload,
        confidence = macro_statement.confidence,
        chunk = chunk,
        macro_statement_number = macro_statement_number,
      }
      add_definition(declaration)
      invalidate_previous_definitions(macro_statement, declared_csname.payload)
    end
    if reaching_definition_type == REACHING_DEFINITION and macro_statement.type == FUNCTION_AND_VARIABLE_DEFINITIONS then
      assert(is_macro_statement(macro_statement))
      for statement_number, statement in ipairs(macro_statement.statements) do
        assert(not is_macro_statement(statement))
        if max_statement_number ~= nil and statement_number > max_statement_number then
          break
        end
        if not is_well_behaved(statement) then
          goto next_statement
        end
        if statement.type == FUNCTION_DEFINITION
          or statement.type == FUNCTION_VARIANT_DEFINITION
          or statement.type == VARIABLE_DEFINITION
        then
          local defined_csname = statement.defined_csname
          assert(defined_csname.type == TEXT)
          local definition = {
            csname = defined_csname.payload,
            confidence = statement.confidence,
            chunk = chunk,
            macro_statement_number = macro_statement_number,
            statement_number = statement_number,
          }
          add_definition(definition)
          invalidate_previous_definitions(statement, defined_csname.payload)
        elseif statement.type == FUNCTION_UNDEFINITION then
          local undefined_csname = statement.undefined_csname
          assert(undefined_csname.type == TEXT)
          invalidate_previous_definitions(statement, undefined_csname.payload)
        else
          error('Unexpected statement type "' .. statement.type .. '"')
        end
        ::next_statement::
      end
    end
  end

  return current_definition_list, current_definition_index, invalidated_statement_index
end

-- Iterate over reaching definitions for a given control sequence name that reach or originate from the current statement.
local function _iterate_reaching_definitions(reaching_definition_type, states, chunk, macro_statement_number, statement_number, csname)
  local incoming_definition_list, incoming_definition_index
    = get_incoming_reaching_definitions(reaching_definition_type, states, chunk, macro_statement_number)
  local current_definition_list, current_definition_index, invalidated_statement_index
    = get_current_reaching_definitions(
      reaching_definition_type,
      states,
      chunk,
      macro_statement_number,
      incoming_definition_list,
      incoming_definition_index,
      statement_number - 1
    )

  local definition_lists = {incoming_definition_list, current_definition_list}
  local definition_indexes = {incoming_definition_index[csname] or {}, current_definition_index[csname] or {}}
  local current_definition_list_number, current_definition_number = 1, 1

  return function()
    while true do
      if current_definition_list_number > #definition_lists then
        return nil
      end
      local definition_list = definition_lists[current_definition_list_number]
      local definition_index = definition_indexes[current_definition_list_number]
      if current_definition_number > #definition_index then
        current_definition_list_number = current_definition_list_number + 1
        current_definition_number = 1
        goto continue
      end
      local definition_number = definition_index[current_definition_number]
      current_definition_number = current_definition_number + 1
      local definition = definition_list[definition_number]
      local other_statement = get_statement_from_location(states, definition)
      if not invalidated_statement_index[other_statement] then
        return definition
      end
      ::continue::
    end
  end
end

-- Determine the reaching definitions after the current statement.
local function get_outgoing_reaching_definitions(states, incoming_definition_list, current_definition_list, invalidated_statement_index)
  local updated_definition_list, updated_definition_index = {}, {}
  local current_reaching_statement_index = {}
  for _, definition_list in ipairs({incoming_definition_list, current_definition_list}) do
    for _, definition in ipairs(definition_list) do
      local statement = get_statement_from_location(states, definition)
      assert(is_well_behaved(statement))
      -- Skip invalidated definitions.
      if invalidated_statement_index[statement] then
        goto next_definition
      end
      -- Record the first occurrence of a definition.
      if current_reaching_statement_index[statement] == nil then
        table.insert(updated_definition_list, definition)
        -- Also index the reaching definitions by defined control sequence names.
        if updated_definition_index[definition.csname] == nil then
          updated_definition_index[definition.csname] = {}
        end
        table.insert(updated_definition_index[definition.csname], definition)
        current_reaching_statement_index[statement] = {
          #updated_definition_list,
          #updated_definition_index[definition.csname],
        }
      -- For repeated occurrences of a definition, keep the ones with the highest confidence.
      else
        local other_definition_list_number, other_definition_index_number = table.unpack(current_reaching_statement_index[statement])
        -- If the current occurrence has a higher confidence, replace the previous occurrence with it.
        local other_definition = updated_definition_list[other_definition_list_number]
        if definition.confidence > other_definition.confidence then
          updated_definition_list[other_definition_list_number] = definition
          updated_definition_index[definition.csname][other_definition_index_number] = definition
        end
      end
      ::next_definition::
    end
  end
  return updated_definition_list, updated_definition_index, current_reaching_statement_index
end

-- Widen the confidences of reaching definitions and determine whether the reaching definitions after the current statement have changed.
local function widen_reaching_definition_confidences(
  reaching_definition_type,
  states,
  chunk,
  statement_number,
  updated_definition_list,
  updated_definition_index,
  current_reaching_statement_index,
  num_incoming_facts,
  confidence_index
)
  local reaching_definitions = states.results.reaching_definitions[reaching_definition_type]

  -- Determine the confidence widening history after the current statement.
  if confidence_index[chunk] == nil then
    confidence_index[chunk] = {}
  end
  local history = confidence_index[chunk][statement_number]
  local incoming_facts_grew
  if history ~= nil then
    assert(history.num_incoming_facts <= num_incoming_facts)
    incoming_facts_grew = history.num_incoming_facts ~= num_incoming_facts
  else
    incoming_facts_grew = true
  end
  -- The flow graph is fixed during the inner loop. The set of evaluated predecessors and the set of definition
  -- statements on each incoming edge can only grow: the merge forms their union, and only the intrinsic confidence
  -- of (un)definition statements determines which definitions are killed. Hence equal incoming fact counts imply
  -- equal sets of incoming facts. New facts may strengthen existing confidence estimates, so reset the widening
  -- history of this vertex on growth. Other vertices retain their histories, avoiding having to revisit them.
  if incoming_facts_grew then
    history = {
      num_incoming_facts = num_incoming_facts,
      weakened_statement_index = {},
    }
    confidence_index[chunk][statement_number] = history
  end
  assert(history ~= nil)

  -- Determine the previous set of definitions, if any.
  if reaching_definitions.lists[chunk] == nil or reaching_definitions.lists[chunk][statement_number] == nil then
    return true
  end
  local previous_definition_list = reaching_definitions.lists[chunk][statement_number]
  assert(previous_definition_list ~= nil)
  assert(#previous_definition_list <= #updated_definition_list)

  -- Check whether the sets of reaching definitions differ in cardinality.
  local any_definitions_changed = #previous_definition_list ~= #updated_definition_list
  -- At a fixed flow graph, the gen/kill transfer functions cannot remove previously reaching definitions as their
  -- incoming sets grow. In particular, if the set of incoming facts has not grown, neither can the outgoing set.
  assert(incoming_facts_grew or not any_definitions_changed)

  -- Widen the confidences of previously reaching definitions and check whether their confidences have changed.
  for _, previous_definition in ipairs(previous_definition_list) do
    local statement = get_statement_from_location(states, previous_definition)
    assert(current_reaching_statement_index[statement] ~= nil)
    local list_number, index_number = table.unpack(current_reaching_statement_index[statement])
    local updated_definition = updated_definition_list[list_number]

    -- As in the outer loop, allow MAYBE -> DEFINITELY -> MAYBE once, then retain MAYBE until new facts arrive here.
    if not incoming_facts_grew and (history.weakened_statement_index[statement] or
        (previous_definition.confidence == DEFINITELY and updated_definition.confidence == MAYBE)) then
      history.weakened_statement_index[statement] = true
      if updated_definition.confidence ~= MAYBE then
        -- Reaching-definition records can be shared by multiple vertices. Never modify a shared record in place.
        updated_definition = make_shallow_copy(updated_definition)
        updated_definition.confidence = MAYBE
        updated_definition_list[list_number] = updated_definition
        updated_definition_index[updated_definition.csname][index_number] = updated_definition
      end
    end
    if previous_definition.confidence ~= updated_definition.confidence then
      any_definitions_changed = true
    end
  end

  return any_definitions_changed
end

-- Widen the confidences of dynamic edges while their topology is unchanged and determine whether any correspondences changed.
local function widen_dynamic_edge_confidences(
  states,
  previous_index,
  num_previous_correspondences,
  function_call_edges,
  variable_use_edges,
  any_inner_analysis_truncated
)
  local current_index = {}
  local num_correspondences, num_preserved_correspondences = 0, 0
  for _, edges_and_edge_types in ipairs({
    {function_call_edges, FUNCTION_CALL, FUNCTION_CALL_RETURN},
    {variable_use_edges, VARIABLE_USE, VARIABLE_USE_RETURN},
  }) do
    -- Every correspondence between a call/use statement and a direct definition produces a call/use edge followed by one or more
    -- continuation edges, either returning directly to the caller or routing control through its branches.
    local edges, use_edge_type, return_edge_type = table.unpack(edges_and_edge_types)
    local history
    for _, edge in ipairs(edges) do
      if edge.type == use_edge_type then
        local use_statement = get_statement_from_location(states, edge.from)
        assert(#edge.hops > 0)
        local definition_statement = get_statement_from_location(states, edge.hops[1])
        if current_index[use_statement] == nil then
          current_index[use_statement] = {}
        end
        assert(current_index[use_statement][definition_statement] == nil)
        history = {
          use_edge = edge,
          continuation_edges = {},
        }
        current_index[use_statement][definition_statement] = history
        num_correspondences = num_correspondences + 1
        if previous_index[use_statement] ~= nil and previous_index[use_statement][definition_statement] ~= nil then
          num_preserved_correspondences = num_preserved_correspondences + 1
        end
      else
        assert(edge.type == return_edge_type or edge.type == TF_BRANCH or edge.type == TF_BRANCH_RETURN)
        assert(history ~= nil and edge.confidence == history.use_edge.confidence)
        table.insert(history.continuation_edges, edge)
      end
    end
  end

  -- Correspondences can only disappear if an inner reaching definitions analysis has been truncated.
  if not any_inner_analysis_truncated then
    assert(num_preserved_correspondences == num_previous_correspondences)
  end

  -- Each correspondence has a fixed collection of edges determined by the call/use and definition statements, independent of reaching
  -- definitions and confidence estimates. For widening and convergence, track changes to the set of correspondences, rather than compare
  -- edge endpoints: different correspondences can produce identical branch edges.
  local topology_changed = num_preserved_correspondences ~= num_previous_correspondences
    or num_preserved_correspondences ~= num_correspondences
  local any_correspondences_changed = topology_changed

  -- Newly discovered correspondences can strengthen existing confidence estimates. Reset all history when the topology
  -- changes by keeping the freshly estimated confidences, including those of previously weakened correspondences.
  -- Each correspondence is processed independently, so the order of iteration cannot affect the order of later processing.
  for use_statement, definition_index in pairs(current_index) do
    for definition_statement, history in pairs(definition_index) do
      assert(#history.continuation_edges > 0)
      local previous_history = previous_index[use_statement] and previous_index[use_statement][definition_statement]
      if previous_history ~= nil then
        -- The branch segments are enumerated in their fixed semantic order. Check that the continuation edges of a previously discovered
        -- correspondence still have the same endpoints and types, regardless of confidence.
        assert(#history.continuation_edges == #previous_history.continuation_edges)
        for edge_number, edge in ipairs(history.continuation_edges) do
          local previous_edge = previous_history.continuation_edges[edge_number]
          assert(edge.type == previous_edge.type and edge.subtype == previous_edge.subtype and
            edge.from.chunk == previous_edge.from.chunk and edge.from.statement_number == previous_edge.from.statement_number and
            edge.to.chunk == previous_edge.to.chunk and edge.to.statement_number == previous_edge.to.statement_number)
        end
      end
      if not topology_changed then
        assert(previous_history ~= nil)
        -- An initially uncertain confidence can strengthen once, but once weakened from DEFINITELY to MAYBE, keep it at MAYBE until the
        -- topology changes. All edges of a correspondence share a confidence estimate, so each correspondence can still change confidence
        -- at most twice.
        if previous_history.weakened or
            (previous_history.use_edge.confidence == DEFINITELY and history.use_edge.confidence == MAYBE) then
          history.weakened = true
          history.use_edge.confidence = MAYBE
          for _, edge in ipairs(history.continuation_edges) do
            edge.confidence = MAYBE
          end
        end
        if previous_history.use_edge.confidence ~= history.use_edge.confidence then
          any_correspondences_changed = true
        end
      end
    end
  end
  return current_index, num_correspondences, any_correspondences_changed
end

-- Count the potential correspondences between well-behaved calls/uses and direct definitions, ignoring reaching definitions.
local function count_potential_correspondences(states, function_call_list, variable_use_list, csname_definition_list)
  -- Index direct definitions by their defined csnames and record the potential base csnames of indirect/variant definitions.
  local num_direct_definitions, base_csname_lists, base_csname_indexes = {}, {}, {}
  for _, chunk_and_statement_number in ipairs(csname_definition_list) do
    local chunk, statement_number = table.unpack(chunk_and_statement_number)
    local results = states[chunk.segment.location.file_number].results
    local macro_statement = get_statement(states, chunk, statement_number)
    assert(macro_statement.type == FUNCTION_AND_VARIABLE_DEFINITIONS)
    for _, statement in ipairs(macro_statement.statements) do
      if not is_well_behaved(statement) or statement.type == FUNCTION_UNDEFINITION then
        goto next_statement
      end
      assert(statement.defined_csname.type == TEXT)
      local defined_csname = statement.defined_csname.payload
      if statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_DIRECT
          or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_DIRECT then
        local text_argument = statement.type == FUNCTION_DEFINITION and statement.replacement_text_argument
          or statement.definition_text_argument
        local segment_number = text_argument.segment_number
        -- Only definitions with nonempty, analyzed replacement/definition texts can produce dynamic edges.
        if segment_number ~= nil then
          local segment = results.segments[segment_number]
          if segment.chunks ~= nil and #segment.chunks > 0 then
            if num_direct_definitions[defined_csname] == nil then
              num_direct_definitions[defined_csname] = 0
            end
            num_direct_definitions[defined_csname] = num_direct_definitions[defined_csname] + 1
          end
        end
      else
        assert(
          statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
          or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_INDIRECT
          or statement.type == FUNCTION_VARIANT_DEFINITION
        )
        if statement.base_csname.type ~= TEXT then
          goto next_statement
        end
        local base_csname = statement.base_csname.payload
        if base_csname_lists[defined_csname] == nil then
          base_csname_lists[defined_csname], base_csname_indexes[defined_csname] = {}, {}
        end
        if base_csname_indexes[defined_csname][base_csname] == nil then
          base_csname_indexes[defined_csname][base_csname] = true
          table.insert(base_csname_lists[defined_csname], base_csname)
        end
      end
      ::next_statement::
    end
  end

  -- For each distinct used csname, count all direct definitions whose names are reachable through zero or more potential base-name
  -- relationships. Visit each name only once, even in the presence of cyclic or overlapping chains of indirect definitions. Ignoring where
  -- the definitions reach provides an upper bound on the number of direct definitions that the reaching definitions analysis can eventually
  -- resolve for any use of this csname.
  local num_available_definitions = {}
  local max_num_correspondences = 0
  for _, csname_use_list_and_type in ipairs({
    {function_call_list, FUNCTION_CALL},
    {variable_use_list, VARIABLE_USE}
  }) do
    local csname_use_list, use_statement_type = table.unpack(csname_use_list_and_type)
    for _, chunk_and_statement_number in ipairs(csname_use_list) do
      local use_statement = get_statement(states, table.unpack(chunk_and_statement_number))
      assert(use_statement.type == use_statement_type)
      assert(use_statement.used_csname.type == TEXT)
      local used_csname = use_statement.used_csname.payload
      if num_available_definitions[used_csname] == nil then
        local csname_list, seen_csnames = {used_csname}, {[used_csname] = true}
        local csname_number, num_definitions = 1, 0
        while csname_number <= #csname_list do
          local csname = csname_list[csname_number]
          num_definitions = num_definitions + (num_direct_definitions[csname] or 0)
          for _, base_csname in ipairs(base_csname_lists[csname] or {}) do
            if not seen_csnames[base_csname] then
              seen_csnames[base_csname] = true
              table.insert(csname_list, base_csname)
            end
          end
          csname_number = csname_number + 1
        end
        num_available_definitions[used_csname] = num_definitions
      end
      max_num_correspondences = max_num_correspondences + num_available_definitions[used_csname]
    end
  end
  return max_num_correspondences
end

-- Draw "dynamic" edges between chunks between all files in a file group. A dynamic edge requires estimation.
local function draw_group_wide_dynamic_edges(states, _, options)
  -- Draw dynamic edges once between all files in the file group, not just individual files.
  if states.results.drew_dynamic_edges ~= nil then
    return
  end
  states.results.drew_dynamic_edges = true

  -- Index an edge in an edge index.
  local function _index_edge(reaching_definition_type, edge_index_name, index_key, edge)
    return __index_edge(reaching_definition_type, states, edge_index_name, index_key, edge)
  end

  -- Collect a list of well-behaved csname definitions/uses and variable declarations.
  local function_call_list, csname_definition_list, variable_declaration_list, variable_use_list = {}, {}, {}, {}
  local num_csname_definitions = 0
  for _, state in ipairs(states) do
    -- Skip statements from files in the current file group that haven't reached the flow analysis.
    if states.results.stopped_early then
      goto next_file
    end
    for _, segment in ipairs(state.results.segments or {}) do
      for _, chunk in ipairs(segment.chunks or {}) do
        for statement_number, macro_statement in chunk.statement_range:enumerate(segment.macro_statements) do
          if macro_statement.type == FUNCTION_CALL and is_well_behaved(macro_statement) then
            table.insert(function_call_list, {chunk, statement_number})
          elseif macro_statement.type == VARIABLE_DECLARATION and is_well_behaved(macro_statement) then
            table.insert(variable_declaration_list, {chunk, statement_number})
          elseif macro_statement.type == VARIABLE_USE and is_well_behaved(macro_statement) then
            table.insert(variable_use_list, {chunk, statement_number})
          elseif macro_statement.type == FUNCTION_AND_VARIABLE_DEFINITIONS then
            local any_well_behaved_csname_definitions = false
            for _, statement in ipairs(macro_statement.statements) do
              if not is_well_behaved(statement) then
                goto next_statement
              end
              if statement.type == FUNCTION_DEFINITION or
                  statement.type == FUNCTION_VARIANT_DEFINITION or
                  statement.type == VARIABLE_DEFINITION then
                any_well_behaved_csname_definitions = true
                num_csname_definitions = num_csname_definitions + 1
              end
              ::next_statement::
            end
            if any_well_behaved_csname_definitions then
              table.insert(csname_definition_list, {chunk, statement_number})
            end
          end
        end
      end
    end
    ::next_file::
  end

  -- Run reaching definitions multiple types for different definition types.
  local reaching_definition_type_list = {}
  for _, reaching_definition_type in pairs(reaching_definition_types) do
    table.insert(reaching_definition_type_list, reaching_definition_type)
  end
  table.sort(reaching_definition_type_list)

  -- Determine edges from function calls and variable uses to function/variable definitions, as discussed in
  -- <https://witiko.github.io/Expl3-Linter-11.5/>.
  local current_function_call_edges, current_variable_use_edges = {}, {}
  local edge_confidence_index, num_correspondences = {}, 0
  local any_correspondences_changed
  local max_inner_loops = get_option('max_reaching_definition_inner_loops', options)
  local max_outer_loops = get_option('max_reaching_definition_outer_loops', options)
  local any_inner_analysis_truncated = false
  local num_outer_loops = 0
  states.results.num_inner_loops = {}
  -- Each correspondence between a call/use and a direct definition produces a call/use edge and a fixed collection of continuation edges.
  -- For conditional calls, include both alternatives regardless of the return-value analysis. Static branch edges are retained, so
  -- discovering a correspondence adds paths to the flow graph without removing any paths.
  --
  -- Let N be the sum, over all call/use statements, of the numbers of potentially available direct definitions (including those reachable
  -- through indirect/variant definitions). The inner reaching definitions analyses converge by confidence widening (see
  -- `get_max_theoretical_inner_loops()`) unless explicitly truncated. Without truncation, the set of correspondences can only grow:
  -- implicit continuations are retained and adding paths cannot remove may-reaching definitions, even in the presence of undefinitions.
  -- Resolving indirect definitions and variants preserves this monotonicity.
  --
  -- There are at most N iterations that grow the topology. At a topology of size m, confidence widening permits at most 2*m further
  -- changing iterations (MAYBE -> DEFINITELY -> MAYBE per correspondence). Summing over m = 1, ..., N gives N + N * (N + 1) = N * (N + 2)
  -- changing iterations. The assertion below permits one final iteration to confirm convergence. We use floating-point multiplication for
  -- the quadratic bound to avoid integer overflow for large groups.
  local max_num_correspondences = count_potential_correspondences(states, function_call_list, variable_use_list, csname_definition_list)
  local max_theoretical_outer_loops = max_num_correspondences * (max_num_correspondences + 2.0)
  repeat
    -- Guard against infinite loops.
    if not any_inner_analysis_truncated then
      assert(num_outer_loops <= max_theoretical_outer_loops)
    elseif max_outer_loops == false and num_outer_loops > max_theoretical_outer_loops then
      -- After truncating an inner analysis, outer-loop convergence is no longer guaranteed.
      -- In the absence of a user-specified limit, use the theoretical bound as a practical limit.
      break
    end

    -- Guard against too many loops, making the processing unbearably slow.
    if max_outer_loops ~= false and num_outer_loops > max_outer_loops then
      break
    end

    -- Run reaching definitions, see <https://en.wikipedia.org/wiki/Reaching_definition#Worklist_algorithm>.
    states.results.reaching_definitions, states.results.edge_indexes = {}, {}
    for _, reaching_definition_type in ipairs(reaching_definition_type_list) do
      -- First of, we will track the reaching definitions themselves.
      states.results.reaching_definitions[reaching_definition_type] = {
        lists = {},
        indexes = {},
      }
      local reaching_definitions = states.results.reaching_definitions[reaching_definition_type]

      -- Index an edge in an edge index.
      local function index_edge(edge_index_name, index_key, edge)
        return _index_edge(reaching_definition_type, edge_index_name, index_key, edge)
      end

      -- Index all explicit "static" and currently estimated "dynamic" incoming and outgoing edges for each statement.
      states.results.edge_indexes[reaching_definition_type] = {}
      local edge_indexes = states.results.edge_indexes[reaching_definition_type]
      edge_indexes.explicit_in, edge_indexes.explicit_out = {}, {}
      local edge_lists = {current_function_call_edges, current_variable_use_edges}
      for _, state in ipairs(states) do
        local edge_category_list = {}
        for edge_category, _ in pairs(state.results.edges or {}) do
          table.insert(edge_category_list, edge_category)
        end
        table.sort(edge_category_list)
        for _, edge_category in ipairs(edge_category_list) do
          local edges = state.results.edges[edge_category]
          assert(edges ~= nil)
          table.insert(edge_lists, edges)
        end
      end
      for _, edges in ipairs(edge_lists) do
        for _, edge in ipairs(edges) do
          index_edge('explicit_in', 'to', edge)
          index_edge('explicit_out', 'from', edge)
        end
      end

      -- Check whether a statement is "interesting". A statement is interesting if it has the potential to consume or affect
      -- the reaching definitions other than just passing along the definitions from the previous statement in the chunk.
      local function is_interesting(chunk, macro_statement_number)
        return _is_interesting(reaching_definition_type, states, chunk, macro_statement_number)
      end

      -- Index all implicit incoming and outgoing pseudo-edges as well.
      edge_indexes.implicit_in, edge_indexes.implicit_out = {}, {}
      for _, state in ipairs(states) do
        -- Skip statements from files in the current file group that haven't reached the flow analysis.
        if state.results.stopped_early then
          goto next_file
        end
        for _, segment in ipairs(state.results.segments or {}) do
          for _, chunk in ipairs(segment.chunks or {}) do
            local previous_interesting_chunk, previous_interesting_statement_number
            local edge_confidence = DEFINITELY

            -- Add an implicit pseudo-edge between pairs of successive interesting statements.
            local function record_interesting_statement(statement_number)
              assert(is_interesting(chunk, statement_number))
              if previous_interesting_statement_number ~= nil then
                local edge = {
                  type = NEXT_INTERESTING_STATEMENT,
                  from = {
                    chunk = previous_interesting_chunk,
                    statement_number = previous_interesting_statement_number,
                  },
                  to = {
                    chunk = chunk,
                    statement_number = statement_number,
                  },
                  confidence = edge_confidence,
                }
                index_edge('implicit_in', 'to', edge)
                index_edge('implicit_out', 'from', edge)
              end
              previous_interesting_chunk, previous_interesting_statement_number = chunk, statement_number
              edge_confidence = DEFINITELY
            end

            for statement_number, statement in chunk.statement_range:enumerate(segment.macro_statements) do
              if is_interesting(chunk, statement_number) then
                record_interesting_statement(statement_number)

                -- Retain the implicit pseudo-edge for potential function calls and variable uses, but reduce its confidence to MAYBE.
                -- Omitting this edge for fully resolved calls or uses could cause the outer fixed-point algorithm to oscillate.
                if statement.type == FUNCTION_CALL or statement.type == VARIABLE_USE then
                  edge_confidence = MAYBE
                  goto next_statement
                end

                local condition_end_chunk, condition_end_statement_number
                if edge_indexes.explicit_out[chunk] ~= nil and edge_indexes.explicit_out[chunk][statement_number] ~= nil then
                  for _, edge in ipairs(edge_indexes.explicit_out[chunk][statement_number]) do
                    -- If the conditional function has a condition, look for outgoing T- and F-branch edges
                    -- at the end of the corresponding boolean expression segment rather than at the call's statement.
                    if edge.type == CONDITION then
                      local condition_segment = edge.to.chunk.segment
                      condition_end_chunk = condition_segment.chunks[#condition_segment.chunks]
                      condition_end_statement_number = condition_end_chunk.statement_range:stop() + 1
                    end
                  end
                  -- Static conditional branches originate either from the call or from the end of its condition. Dynamic branch edges
                  -- originate from the end of replacement texts and cannot affect this decision.
                  local branch_from_chunk = condition_end_chunk or chunk
                  local branch_from_statement_number = condition_end_statement_number or statement_number
                  local has_t_branch, has_f_branch = false, false
                  for _, edge in ipairs(edge_indexes.explicit_out[branch_from_chunk][branch_from_statement_number]) do
                    if edge.type == TF_BRANCH then
                      if edge.subtype == T_BRANCH then
                        has_t_branch = true
                      else
                        assert(edge.subtype == F_BRANCH)
                        has_f_branch = true
                      end
                    end
                  end
                  -- If both branches are represented, the continuation goes through their return edges.
                  if has_t_branch and has_f_branch then
                    previous_interesting_statement_number = nil
                  elseif condition_end_chunk ~= nil then
                    -- Otherwise, route the implicit alternative through the condition as well.
                    previous_interesting_chunk = condition_end_chunk
                    previous_interesting_statement_number = condition_end_statement_number
                  end
                end
              end
              ::next_statement::
            end
            record_interesting_statement(chunk.statement_range:stop() + 1)
          end
        end
        ::next_file::
      end

      -- Initialize a stack of changed statements to all well-behaved function (variant) definitions.
      local changed_statements_list, changed_statements_index = {}, {}

      -- Add a changed statement on the top of the stack.
      local function add_changed_statement(chunk, statement_number)
        -- Get the stack of statements for the given chunk, inserting it if it doesn't exist.
        local chunk_statements
        if changed_statements_index[chunk] == nil then
          chunk_statements = {
            chunk = chunk,
            statement_numbers_list = {},
            statement_numbers_index = {},
          }
          table.insert(changed_statements_list, chunk_statements)
          changed_statements_index[chunk] = #changed_statements_list
        else
          chunk_statements = changed_statements_list[changed_statements_index[chunk]]
        end

        -- Insert the statement to the stack if it isn't there already.
        local statement_numbers_list = chunk_statements.statement_numbers_list
        local statement_numbers_index = chunk_statements.statement_numbers_index
        if statement_numbers_index[statement_number] == nil then
          table.insert(statement_numbers_list, statement_number)
          statement_numbers_index[statement_number] = #statement_numbers_list
        end
      end

      -- Pop a changed statement off the top of stack.
      local function pop_changed_statement()
        -- Pick a statement from the stack of changed statements.
        local chunk_statements = changed_statements_list[#changed_statements_list]
        local chunk = chunk_statements.chunk
        local statement_numbers_list = chunk_statements.statement_numbers_list
        local statement_numbers_index = chunk_statements.statement_numbers_index
        assert(#statement_numbers_list > 0)
        local statement_number = statement_numbers_list[#statement_numbers_list]

        -- Remove the statement from the stack.
        if #statement_numbers_list > 1 then
          -- If there are remaining statements from the top chunk of the stack, keep the chunk at the stack.
          table.remove(statement_numbers_list)
          statement_numbers_index[statement_number] = nil
        else
          -- Otherwise, remove the chunk from the stack as well.
          table.remove(changed_statements_list)
          changed_statements_index[chunk] = nil
        end

        return chunk, statement_number
      end

      -- Record the initial changed statements based on the current type of reaching definitions.
      local initial_changed_statements, num_definitions
      if reaching_definition_type == REACHING_DEFINITION then
        initial_changed_statements = csname_definition_list
        num_definitions = num_csname_definitions
      elseif reaching_definition_type == REACHING_DECLARATION then
        initial_changed_statements = variable_declaration_list
        num_definitions = #variable_declaration_list
      else
        error('Unexpected reaching definition type "' .. reaching_definition_type .. '"')
      end
      for _, chunk_and_statement_number in ipairs(initial_changed_statements) do
        local chunk, statement_number = table.unpack(chunk_and_statement_number)
        add_changed_statement(chunk, statement_number)
      end

      -- Bound the number of worklist pops in a fixed flow graph.
      local function get_max_theoretical_inner_loops()
        -- Let D be the number of well-behaved definition or declaration statements for the current type of reaching definitions.
        --
        -- A vertex v with in-degree i can receive at most i * (D + 1) incoming facts: one per evaluated incoming edge plus
        -- at most D definitions per edge. Each fact can be discovered only once. The initial evaluation and each growth
        -- of incoming facts can change the outgoing set or reset its confidence history at most once.
        --
        -- Between such growth events, the outgoing set is fixed, and each of its at most D definitions can change
        -- confidence at most twice. Thus v can change at most (1 + i * (D + 1)) * (1 + 2 * D) times.
        --
        -- Each change can enqueue at most as many vertices as there are outgoing edges from v. Every worklist pop must
        -- correspond to an initial seed or a subsequent enqueue, including pops that leave the vertex unchanged.
        -- Sum the product of this bound and the out-degree over all vertices (counting parallel edges as well), and add
        -- the number of initial seeds. We use floating point to avoid integer overflow.
        local max_num_loops = #initial_changed_statements
        -- Only accumulate a numerical bound here, without scheduling any vertices.
        for _, out_edge_index in ipairs({edge_indexes.explicit_out, edge_indexes.implicit_out}) do
          for chunk, statement_index in pairs(out_edge_index) do
            for statement_number, edges in pairs(statement_index) do
              local in_degree = 0
              for _, in_edge_index in ipairs({edge_indexes.explicit_in, edge_indexes.implicit_in}) do
                if in_edge_index[chunk] ~= nil and in_edge_index[chunk][statement_number] ~= nil then
                  in_degree = in_degree + #in_edge_index[chunk][statement_number]
                end
              end
              local max_num_changes = (1 + in_degree * (num_definitions + 1.0)) * (1 + 2.0 * num_definitions)
              max_num_loops = max_num_loops + #edges * max_num_changes
            end
          end
        end
        return max_num_loops
      end

      -- Iterate over the changed statements until convergence.
      local num_inner_loops, confidence_index = 0, {}
      local max_theoretical_inner_loops = get_max_theoretical_inner_loops()
      while #changed_statements_list > 0 do
        -- Guard against infinite loops.
        assert(num_inner_loops < max_theoretical_inner_loops)

        -- Guard against too many loops, making the processing unbearably slow.
        if max_inner_loops ~= false and num_inner_loops > max_inner_loops then
          any_inner_analysis_truncated = true
          break
        end

        -- Pick a statement from the stack of changed statements.
        local chunk, statement_number = pop_changed_statement()

        -- Determine the reaching definitions from before the current statement.
        local incoming_definition_list, incoming_definition_index, num_incoming_facts
          = get_incoming_reaching_definitions(reaching_definition_type, states, chunk, statement_number)

        -- Determine the definitions and undefinitions from the current statement.
        local current_definition_list, _, invalidated_statement_index
          = get_current_reaching_definitions(
              reaching_definition_type,
              states,
              chunk,
              statement_number,
              incoming_definition_list,
              incoming_definition_index
            )

        -- Determine the reaching definitions after the current statement.
        local updated_definition_list, updated_definition_index, current_reaching_statement_index
          = get_outgoing_reaching_definitions(
              states,
              incoming_definition_list,
              current_definition_list,
              invalidated_statement_index
            )

        -- Update the stack of changed statements.
        if widen_reaching_definition_confidences(
          reaching_definition_type,
          states,
          chunk,
          statement_number,
          updated_definition_list,
          updated_definition_index,
          current_reaching_statement_index,
          num_incoming_facts,
          confidence_index
        ) then
          -- Insert the successive statements into the stack of changed statements.
          for _, out_edge_index in ipairs({edge_indexes.explicit_out, edge_indexes.implicit_out}) do
            if out_edge_index[chunk] ~= nil and out_edge_index[chunk][statement_number] ~= nil then
              for _, edge in ipairs(out_edge_index[chunk][statement_number]) do
                add_changed_statement(edge.to.chunk, edge.to.statement_number)
              end
            end
          end

          -- Update the reaching definitions.
          if reaching_definitions.lists[chunk] == nil then
            assert(reaching_definitions.indexes[chunk] == nil)
            reaching_definitions.lists[chunk] = {}
            reaching_definitions.indexes[chunk] = {}
          end
          if reaching_definitions.lists[chunk][statement_number] == nil then
            assert(reaching_definitions.indexes[chunk][statement_number] == nil)
            reaching_definitions.lists[chunk][statement_number] = {}
            reaching_definitions.indexes[chunk][statement_number] = {}
          end
          reaching_definitions.lists[chunk][statement_number] = updated_definition_list
          reaching_definitions.indexes[chunk][statement_number] = updated_definition_index
        end

        num_inner_loops = num_inner_loops + 1
      end
      states.results.num_inner_loops[reaching_definition_type] = num_inner_loops
    end

    -- Update the current estimation of the function call and variable use edges.
    local reaching_definitions = states.results.reaching_definitions[REACHING_DEFINITION]
    current_function_call_edges, current_variable_use_edges = {}, {}
    states.results.csname_declaration_in_edge_index = {}
    states.results.csname_definition_in_edge_index = {}
    states.results.elided_csname_use_out_edge_index = {}

    -- Record potential return-value dependencies independently of whether a flow edge can be drawn. Recompute these
    -- indexes in each outer iteration, but do not use them to change the reaching definitions or the dynamic edges.
    -- For function calls, record the terminal direct definitions; for indirect/variant definitions, record their immediate bases.
    -- Separately index dependents with unresolved definitions, and calls whose branches are not fully represented by dynamic edges.
    local return_value_definition_lists, return_value_definition_indexes = {}, {}
    local unresolved_return_value_dependency_index, incomplete_tf_branch_statement_index = {}, {}
    states.results.return_value_definition_lists = return_value_definition_lists
    states.results.unresolved_return_value_dependency_index = unresolved_return_value_dependency_index
    states.results.incomplete_tf_branch_statement_index = incomplete_tf_branch_statement_index

    local function record_return_value_definition(statement, definition_statement)
      if definition_statement.type ~= FUNCTION_DEFINITION and definition_statement.type ~= FUNCTION_VARIANT_DEFINITION then
        unresolved_return_value_dependency_index[statement] = true
        return
      end
      if return_value_definition_lists[statement] == nil then
        return_value_definition_lists[statement], return_value_definition_indexes[statement] = {}, {}
      end
      if return_value_definition_indexes[statement][definition_statement] == nil then
        return_value_definition_indexes[statement][definition_statement] = true
        table.insert(return_value_definition_lists[statement], definition_statement)
      end
    end

    for _, edge_types_statement_list_and_current_edges in ipairs({
      {FUNCTION_CALL, FUNCTION_CALL_RETURN, function_call_list, current_function_call_edges},
      {VARIABLE_USE, VARIABLE_USE_RETURN, variable_use_list, current_variable_use_edges},
    }) do
      local outgoing_edge_type, incoming_edge_type, statement_list, current_edges
        = table.unpack(edge_types_statement_list_and_current_edges)
      assert(type(statement_list) == "table")
      assert(type(current_edges) == "table")
      for _, csname_use_chunk_and_statement_number in ipairs(statement_list) do
        -- For each function call and variable use, first copy relevant reaching definitions to a temporary list.
        local csname_use_chunk, csname_use_statement_number = table.unpack(csname_use_chunk_and_statement_number)
        if reaching_definitions.indexes[csname_use_chunk] == nil or
            reaching_definitions.indexes[csname_use_chunk][csname_use_statement_number] == nil then
          goto next_csname_use
        end
        local csname_use_statement = get_statement(states, csname_use_chunk, csname_use_statement_number)
        assert(is_well_behaved(csname_use_statement))

        -- A use with unresolved definitions may return outside the represented flow paths. Keep its static alternatives.
        local function record_unresolved_definition()
          if outgoing_edge_type == FUNCTION_CALL then
            unresolved_return_value_dependency_index[csname_use_statement] = true
          end
          if csname_use_statement.tf_branch_segments ~= nil then
            incomplete_tf_branch_statement_index[csname_use_statement] = true
          end
        end

        local intermediate_reaching_definition_list = {}
        local reaching_definition_index = reaching_definitions.indexes[csname_use_chunk][csname_use_statement_number]
        local used_csname = csname_use_statement.used_csname.payload
        for _, definition in ipairs(reaching_definition_index[used_csname] or {}) do
          assert(definition.csname == used_csname)
          table.insert(intermediate_reaching_definition_list, definition)
        end

        -- Then, resolve all function variant and indirect function/variable definitions to the originating direct function/variable
        -- definitions, if any.
        local reaching_definition_number, seen_reaching_statements = 1, {}
        local reaching_definition_list = {}
        while reaching_definition_number <= #intermediate_reaching_definition_list do
          local definition = intermediate_reaching_definition_list[reaching_definition_number]
          local chunk, macro_statement_number, statement_number
            = definition.chunk, definition.macro_statement_number, definition.statement_number

          -- Iterate over reaching definitions for a given control sequence name that reach or originate from the current statement.
          local function iterate_reaching_definitions(reaching_definition_type, csname)
            return _iterate_reaching_definitions(
              reaching_definition_type,
              states,
              chunk,
              macro_statement_number,
              statement_number,
              csname
            )
          end

          local statement = get_statement(states, chunk, macro_statement_number, statement_number)
          assert(is_well_behaved(statement))
          -- Detect any loops within the graph.
          if seen_reaching_statements[statement] ~= nil then
            goto next_reaching_statement
          end
          seen_reaching_statements[statement] = true
          if statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_DIRECT
              or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_DIRECT then
            -- Simply record the direct function/variable definitions.
            table.insert(reaching_definition_list, definition)
            -- If there are declarations that reach these definitions, index those declarations.
            assert(statement.defined_csname.type == TEXT)
            local defined_csname = statement.defined_csname.payload
            for declaration in iterate_reaching_definitions(REACHING_DECLARATION, defined_csname) do
              assert(declaration.csname == defined_csname)
              local other_chunk, other_macro_statement_number, other_statement_number
                = declaration.chunk, declaration.macro_statement_number, declaration.statement_number
              local other_statement = get_statement(states, other_chunk, other_macro_statement_number, other_statement_number)
              assert(is_well_behaved(other_statement))
              states.results.csname_declaration_in_edge_index[other_statement] = true
            end
          elseif statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
              or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_INDIRECT
              or statement.type == FUNCTION_VARIANT_DEFINITION then
            -- Resolve the indirect function/variable definitions and function variant definitions.
            if reaching_definitions.lists[chunk] ~= nil and
                reaching_definitions.lists[chunk][macro_statement_number] ~= nil then
              -- Elide calls to indirect function/variable definitions and index those definitions.
              states.results.elided_csname_use_out_edge_index[csname_use_statement] = true
              states.results.csname_definition_in_edge_index[statement] = true
              local other_reaching_definition_index = reaching_definitions.indexes[chunk][macro_statement_number]
              if statement.base_csname.type ~= TEXT then
                record_unresolved_definition()
                goto next_reaching_statement
              end
              local base_csname = statement.base_csname.payload
              local base_definitions = other_reaching_definition_index[base_csname] or {}
              if #base_definitions == 0 then
                record_unresolved_definition()
              end
              for _, other_definition in ipairs(base_definitions) do
                assert(other_definition.csname == base_csname)
                local other_chunk, other_macro_statement_number, other_statement_number
                  = other_definition.chunk, other_definition.macro_statement_number, other_definition.statement_number
                local other_statement = get_statement(states, other_chunk, other_macro_statement_number, other_statement_number)
                assert(is_well_behaved(other_statement))
                -- Record every immediate base definition, even if it has no analyzed replacement text.
                if outgoing_edge_type == FUNCTION_CALL and statement.type ~= VARIABLE_DEFINITION then
                  record_return_value_definition(statement, other_statement)
                end
                -- Copy the base definition before weakening its confidence or recording a hop, so that the hop chain
                -- cannot modify any reaching definitions or other hop chains.
                local combined_definition = make_shallow_copy(other_definition)
                combined_definition.confidence = math.min(definition.confidence, other_definition.confidence)
                -- Record the next hop towards the function call or variable use.
                combined_definition.next_hop = definition
                table.insert(intermediate_reaching_definition_list, combined_definition)
              end
            else
              record_unresolved_definition()
            end
          else
            local message = 'Unexpected statement type "' .. statement.type .. '"'
            if statement.subtype ~= nil then
              message = message .. ' and subtype "' .. statement.subtype .. '"'
            end
            error(message)
          end
          ::next_reaching_statement::
          reaching_definition_number = reaching_definition_number + 1
        end

        -- Draw the function call and variable use edges.
        for _, csname_definition in ipairs(reaching_definition_list) do
          local csname_definition_statement = get_statement_from_location(states, csname_definition)
          assert(is_well_behaved(csname_definition_statement))

          -- Include direct definitions even when their replacement texts have no corresponding flow edges.
          if outgoing_edge_type == FUNCTION_CALL then
            record_return_value_definition(csname_use_statement, csname_definition_statement)
          end
          if csname_use_statement.tf_branch_segments ~= nil and not csname_definition_statement.is_conditional then
            incomplete_tf_branch_statement_index[csname_use_statement] = true
          end

          -- Index the definitions used in the function calls / variable uses.
          states.results.csname_definition_in_edge_index[csname_definition_statement] = true

          -- Determine the segment of the function/varuable definition replacement/definition text.
          local results = states[csname_definition.chunk.segment.location.file_number].results
          local to_segment_number
          if csname_definition_statement.type == FUNCTION_DEFINITION then
            assert(csname_definition_statement.subtype == FUNCTION_DEFINITION_DIRECT)
            to_segment_number = csname_definition_statement.replacement_text_argument.segment_number
          elseif csname_definition_statement.type == VARIABLE_DEFINITION then
            assert(csname_definition_statement.subtype == VARIABLE_DEFINITION_DIRECT)
            to_segment_number = csname_definition_statement.definition_text_argument.segment_number
          else
            error(
              string.format(
                'Unexpected statement type "%s" and subtype "%s"',
                csname_definition_statement.type,
                csname_definition_statement.subtype
              )
            )
          end
          if to_segment_number == nil then
            if csname_use_statement.tf_branch_segments ~= nil then
              incomplete_tf_branch_statement_index[csname_use_statement] = true
            end
            states.results.elided_csname_use_out_edge_index[csname_use_statement] = true
            goto next_csname_definition
          end
          local to_segment = results.segments[to_segment_number]

          -- Elide calls to definitions without chunks.
          if to_segment.chunks == nil or #to_segment.chunks == 0 then
            -- Empty replacement texts cannot return a value, but nonempty unanalyzed replacement texts may enter either
            -- conditional branch.
            if csname_use_statement.tf_branch_segments ~= nil and #to_segment.transformed_tokens.token_range > 0 then
              incomplete_tf_branch_statement_index[csname_use_statement] = true
            end
            states.results.elided_csname_use_out_edge_index[csname_use_statement] = true
            goto next_csname_definition
          end

          -- Determine the edge confidence.
          local edge_confidence
          if #reaching_definition_list > 1 then
            -- If there are multiple definitions for this function call, then it's uncertain which one will be used.
            edge_confidence = MAYBE
          else
            -- Otherwise, use the minimum of the function/variable definition statement confidence and the edge confidences along
            -- the maximum-confidence path from the function/variable definition statement to the function call / variable use
            -- statement.
            edge_confidence = csname_definition.confidence
          end
          assert(edge_confidence >= MAYBE)

          -- Determine the list of hops from the direct function/variable definitions to the function/variable calls.
          local hops = {csname_definition}
          do
            local definition = csname_definition
            while definition.next_hop ~= nil do
              definition = definition.next_hop
              table.insert(hops, definition)
            end
          end

          -- Draw the edges.
          local use_edge_to_chunk = to_segment.chunks[1]
          local use_edge_to_statement_number = use_edge_to_chunk.statement_range:start()
          local use_edge = {
            type = outgoing_edge_type,
            from = {
              chunk = csname_use_chunk,
              statement_number = csname_use_statement_number,
            },
            to = {
              chunk = use_edge_to_chunk,
              statement_number = use_edge_to_statement_number,
            },
            confidence = edge_confidence,
            -- The following attributes are specific to the edge type.
            hops = hops,
          }
          local return_edge_from_chunk = to_segment.chunks[#to_segment.chunks]
          local return_edge_from_statement_number = return_edge_from_chunk.statement_range:stop() + 1
          local return_edge = {
            type = incoming_edge_type,
            from = {
              chunk = return_edge_from_chunk,
              statement_number = return_edge_from_statement_number,
            },
            to = {
              chunk = csname_use_chunk,
              statement_number = csname_use_statement_number + 1,
            },
            confidence = edge_confidence,
          }
          table.insert(current_edges, use_edge)
          if csname_definition_statement.is_conditional and csname_use_statement.tf_branch_segments ~= nil then
            -- Route the return from a conditional function through all its analyzed branches. Do not prune any alternatives or remove the
            -- static branch edges: the collection of edges for this correspondence must remain independent of other correspondences,
            -- confidence estimates, and return-value estimates.
            local represented_subtypes = {}
            local csname_use_results = states[csname_use_chunk.segment.location.file_number].results
            local static_tf_branch_edge_index = csname_use_results.static_tf_branch_edge_index[csname_use_statement]
            for segment in get_all_tf_branches_for(states, csname_use_statement) do
              assert(segment.subtype == T_TYPE_ARGUMENTS or segment.subtype == F_TYPE_ARGUMENTS)
              local subtype = segment.subtype == T_TYPE_ARGUMENTS and T_BRANCH or F_BRANCH
              if segment.chunks ~= nil and #segment.chunks > 0 then
                local static_tf_branch_edges = static_tf_branch_edge_index and static_tf_branch_edge_index[segment]
                local branch_edge_to_chunk = segment.chunks[1]
                local branch_edge_to_statement_number = branch_edge_to_chunk.statement_range:start()
                local branch_edge = {
                  type = TF_BRANCH,
                  from = return_edge.from,
                  to = {
                    chunk = branch_edge_to_chunk,
                    statement_number = branch_edge_to_statement_number,
                  },
                  confidence = edge_confidence,
                  subtype = subtype,
                  -- Temporary reference to the superseded static edge, removed when recording the dynamic edge after the outer loop.
                  _static_edge = static_tf_branch_edges and static_tf_branch_edges.branch_edge,
                }
                local branch_return_edge_from_chunk = segment.chunks[#segment.chunks]
                local branch_return_edge_from_statement_number = branch_return_edge_from_chunk.statement_range:stop() + 1
                local branch_return_edge = {
                  type = TF_BRANCH_RETURN,
                  from = {
                    chunk = branch_return_edge_from_chunk,
                    statement_number = branch_return_edge_from_statement_number,
                  },
                  to = return_edge.to,
                  confidence = edge_confidence,
                  subtype = subtype,
                  -- Temporary reference to the superseded static edge, removed when recording the dynamic edge after the outer loop.
                  _static_edge = static_tf_branch_edges and static_tf_branch_edges.return_edge,
                }
                table.insert(current_edges, branch_edge)
                table.insert(current_edges, branch_return_edge)
                represented_subtypes[subtype] = true
              end
            end
            -- Continue directly from the replacement text for implicit or unrepresented branches.
            for _, subtype in ipairs({T_BRANCH, F_BRANCH}) do
              if not represented_subtypes[subtype] then
                local branch_return_edge = make_shallow_copy(return_edge)
                branch_return_edge.type = TF_BRANCH_RETURN
                branch_return_edge.subtype = subtype
                table.insert(current_edges, branch_return_edge)
              end
            end
          else
            table.insert(current_edges, return_edge)
          end
          ::next_csname_definition::
        end
        ::next_csname_use::
      end
    end

    edge_confidence_index, num_correspondences, any_correspondences_changed = widen_dynamic_edge_confidences(
      states,
      edge_confidence_index,
      num_correspondences,
      current_function_call_edges,
      current_variable_use_edges,
      any_inner_analysis_truncated
    )
    num_outer_loops = num_outer_loops + 1
  until not any_correspondences_changed
  states.results.num_outer_loops = num_outer_loops

  -- Record the branch edges of each conditional call and its potential direct definitions, for the return-value analysis.
  -- Keep the correspondences in the order in which the dynamic edges are recorded, both overall and for each call.
  local tf_branch_correspondence_list, tf_branch_correspondence_index = {}, {}
  states.results.tf_branch_correspondence_list = tf_branch_correspondence_list
  states.results.tf_branch_correspondence_index = tf_branch_correspondence_index

  -- Record and index the determined edges and identify the superseded static edges.
  local edge_indexes = states.results.edge_indexes[REACHING_DEFINITION]
  local pruned_static_edge_index = {}

  states.results.csname_use = {}

  states.results.csname_use.statement_lists, states.results.csname_use.statement_indexes = {}, {}
  local statement_lists, statement_indexes = states.results.csname_use.statement_lists, states.results.csname_use.statement_indexes

  states.results.csname_use.unprotected_function_definition_lists = {}
  local unprotected_function_definition_lists = states.results.csname_use.unprotected_function_definition_lists

  states.results.csname_use.hop_lists, states.results.csname_use.next_hop_indexes = {}, {}
  local hop_lists, next_hop_indexes = states.results.csname_use.hop_lists, states.results.csname_use.next_hop_indexes

  for _, current_edges_edge_index_name_and_edge_type in ipairs({
    {current_function_call_edges, "function_call_out", FUNCTION_CALL},
    {current_variable_use_edges, "variable_use_out", VARIABLE_USE},
  }) do
    local current_edges, edge_index_name, edge_type = table.unpack(current_edges_edge_index_name_and_edge_type)
    assert(type(current_edges) == "table")

    edge_indexes[edge_index_name] = {}

    statement_lists[edge_type], statement_indexes[edge_type] = {}, {}
    local statement_list, statement_index = statement_lists[edge_type], statement_indexes[edge_type]

    hop_lists[edge_type], next_hop_indexes[edge_type] = {}, {}
    local hop_list, next_hop_index, seen_hops = hop_lists[edge_type], next_hop_indexes[edge_type], {}

    for _, edge in ipairs(current_edges) do

      -- Record the edges.
      local results = states[edge.from.chunk.segment.location.file_number].results
      assert(results.edges ~= nil)
      if results.edges[DYNAMIC] == nil then
        results.edges[DYNAMIC] = {}
      end
      table.insert(results.edges[DYNAMIC], edge)

      -- Skip further processing for continuation edges.
      if edge.type ~= edge_type then
        goto next_edge
      end

      assert(#edge.hops > 0)

      local csname_use_statement_location = edge.from
      local csname_use_statement = get_statement_from_location(states, csname_use_statement_location)
      local definition = edge.hops[1]
      local definition_file_number = definition.chunk.segment.location.file_number
      local definition_statement = get_statement_from_location(states, definition)

      -- Record and index the T- and F-branch correspondences.
      if definition_statement.is_conditional and csname_use_statement.tf_branch_segments ~= nil then
        local history = edge_confidence_index[csname_use_statement][definition_statement]
        assert(history.use_edge == edge)

        -- Prune static branch edges only if all potential definitions of the call are represented by dynamic branch edges.
        for _, continuation_edge in ipairs(history.continuation_edges) do
          if continuation_edge._static_edge ~= nil then
            if not states.results.incomplete_tf_branch_statement_index[csname_use_statement] then
              pruned_static_edge_index[continuation_edge._static_edge] = true
            end
            continuation_edge._static_edge = nil
          end
        end

        local correspondence = {
          statement = csname_use_statement,
          definition_statement = definition_statement,
          edges = history.continuation_edges,
        }
        if tf_branch_correspondence_index[csname_use_statement] == nil then
          tf_branch_correspondence_index[csname_use_statement] = {}
        end
        table.insert(tf_branch_correspondence_list, correspondence)
        table.insert(tf_branch_correspondence_index[csname_use_statement], correspondence)
      end

      -- Index the edges by their originating statements.
      _index_edge(REACHING_DEFINITION, edge_index_name, 'from', edge)

      -- Record the statements used in the edges.
      table.insert(statement_list, csname_use_statement_location)
      if statement_index[definition_statement] == nil then
        statement_index[definition_statement] = {}
      end
      table.insert(statement_index[definition_statement], edge.from)

      if definition_statement.type == FUNCTION_DEFINITION and
        definition_statement.subtype == FUNCTION_DEFINITION_DIRECT and
        not definition_statement.is_protected
      then
        if unprotected_function_definition_lists[definition_file_number] == nil then
          unprotected_function_definition_lists[definition_file_number] = {}
        end
        table.insert(unprotected_function_definition_lists[definition_file_number], definition)
      end

      -- Index the immediate base definitions of each indirect/variant definition and function call/variable use.
      local previous_definition
      for _, other_definition in ipairs(edge.hops) do
        local other_statement = get_statement_from_location(states, other_definition)
        if previous_definition ~= nil then
          if next_hop_index[other_statement] == nil then
            next_hop_index[other_statement] = {}
          end
          table.insert(next_hop_index[other_statement], previous_definition)
        end
        if seen_hops[other_statement] == nil then
          seen_hops[other_statement] = true
          table.insert(hop_list, other_definition)
        end
        previous_definition = other_definition
      end
      if next_hop_index[csname_use_statement] == nil then
        next_hop_index[csname_use_statement] = {}
      end
      table.insert(next_hop_index[csname_use_statement], previous_definition)

      ::next_edge::
    end
  end

  -- Remove the superseded edges from the flow graph, but retain the reaching definitions and their edge indexes as an
  -- overapproximation computed on the unpruned graph, including for diagnostics that reconstruct incoming reaching definitions.
  for _, state in ipairs(states) do
    local static_edges = state.results.edges and state.results.edges[STATIC]
    if static_edges ~= nil then
      local new_static_edges = {}
      for _, edge in ipairs(static_edges) do
        if pruned_static_edge_index[edge] == nil then
          table.insert(new_static_edges, edge)
        end
      end
      state.results.edges[STATIC] = new_static_edges
    end
  end
end

-- Produce all indirect/variant definitions used in function call edges that are relevant for the expandability analysis.
local function get_called_function_definitions(states)
  local other_statement_locations = states.results.csname_use.hop_lists[FUNCTION_CALL]
  assert(other_statement_locations ~= nil)

  local other_statement_number = 1
  return function()
    if other_statement_number > #other_statement_locations then
      return nil
    else
      local other_statement_location = other_statement_locations[other_statement_number]
      local other_statement = get_statement_from_location(states, other_statement_location)
      other_statement_number = other_statement_number + 1
      return other_statement
    end
  end
end

-- Determine the immediate potential function definitions for a function call or indirect/variant definition using
-- function call edges.
local function get_edge_based_function_definitions_for(states, statement)
  assert(
    statement.type == FUNCTION_CALL or
    statement.type == FUNCTION_VARIANT_DEFINITION or
    statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
  )

  local other_statement_locations = states.results.csname_use.next_hop_indexes[FUNCTION_CALL][statement]
  if other_statement_locations == nil then
    return empty_iterator
  end
  assert(other_statement_locations ~= nil)

  local other_statement_number = 1
  return function()
    if other_statement_number > #other_statement_locations then
      return nil
    else
      local other_statement_location = other_statement_locations[other_statement_number]
      local other_statement = get_statement_from_location(states, other_statement_location)
      other_statement_number = other_statement_number + 1
      return other_statement
    end
  end
end

-- Produce all function call statements used in function call edges that are relevant for the expandability analysis.
local function get_reachable_function_calls(states)
  local other_statement_locations = states.results.csname_use.statement_lists[FUNCTION_CALL]
  assert(other_statement_locations ~= nil)

  local other_statement_number = 1
  return function()
    if other_statement_number > #other_statement_locations then
      return nil
    else
      local other_statement_location = other_statement_locations[other_statement_number]
      local other_statement = get_statement_from_location(states, other_statement_location)
      other_statement_number = other_statement_number + 1
      return other_statement_location.chunk.segment, other_statement
    end
  end
end

-- Determine the potential function calls for a function (variant) definition using function call edges.
local function get_edge_based_function_calls_for(states, statement)
  assert(statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)

  local other_statement_locations = states.results.csname_use.statement_indexes[FUNCTION_CALL][statement]
  if other_statement_locations == nil then
    return empty_iterator
  end
  assert(other_statement_locations ~= nil)

  local other_statement_number = 1
  return function()
    if other_statement_number > #other_statement_locations then
      return nil
    else
      local other_statement_location = other_statement_locations[other_statement_number]
      local other_statement = get_statement_from_location(states, other_statement_location)
      other_statement_number = other_statement_number + 1
      return other_statement_location.chunk.segment, other_statement
    end
  end
end

-- Determine the subtype of the flow graph edges for a branch segment.
local function get_tf_branch_subtype(segment)
  assert(segment.type == TF_TYPE_ARGUMENTS)
  if segment.subtype == T_TYPE_ARGUMENTS then
    return T_BRANCH
  else
    assert(segment.subtype == F_TYPE_ARGUMENTS)
    return F_BRANCH
  end
end

-- Determine the return values of function definitions and segments, using reaching definitions and conditional branch edges.
-- Process return value types independently, sharing a growing dependency graph: a newly established truth value can enable
-- branches that contribute return values of any type.
local function determine_return_values(states, _, _)
  -- Estimate return values once for all files in the file group.
  if states.results.determined_return_values ~= nil then
    return
  end
  states.results.determined_return_values = true

  assert(states.results.drew_dynamic_edges)

  local tf_branch_return_value_types = {
    [T_BRANCH] = "maybe_returns_true",
    [F_BRANCH] = "maybe_returns_false",
  }

  -- Determine the return-value type corresponding to a T- or F-branch.
  local function get_tf_branch_return_value_type(segment)
    return tf_branch_return_value_types[get_tf_branch_subtype(segment)]
  end

  local tf_branch_correspondence_list = states.results.tf_branch_correspondence_list
  local tf_branch_correspondence_index = states.results.tf_branch_correspondence_index

  local function get_function_definitions()
    return _get_function_definitions(states)
  end

  local function get_function_definitions_for(statement)
    local definitions = states.results.return_value_definition_lists[statement] or {}
    local definition_number = 0
    return function()
      definition_number = definition_number + 1
      return definitions[definition_number]
    end
  end

  local function get_function_calls()
    return _get_function_calls(false, states)
  end

  local function get_tf_branches()
    return get_all_tf_branches(states)
  end

  -- Preserve both alternatives of conditional calls for which the static branches have not been superseded, including
  -- calls with separately analyzed boolean expressions.
  local static_tf_branch_statement_index = {}
  for _, state in ipairs(states) do
    for _, edge in ipairs(state.results.edges and state.results.edges[STATIC] or {}) do
      if edge.type == TF_BRANCH_RETURN then
        local statement = get_statement(states, edge.to.chunk, edge.to.statement_number - 1)
        static_tf_branch_statement_index[statement] = true
      end
    end
  end

  -- Keep objects and dependencies in discovery order for deterministic scheduling, and index them to avoid duplicates.
  local object_list, object_index = {}, {}
  local dependent_lists, dependent_indexes = {}, {}
  local tf_branch_dependent_lists, tf_branch_dependent_indexes = {}, {}

  -- Record a dependency along which return-value estimates propagate, and indicate whether it is new.
  local function add_dependency(object, dependent)
    assert(object_index[object] ~= nil)
    assert(object_index[dependent] ~= nil)
    if dependent_lists[object] == nil then
      dependent_lists[object], dependent_indexes[object] = {}, {}
    end
    if dependent_indexes[object][dependent] ~= nil then
      return false
    end
    dependent_indexes[object][dependent] = true
    table.insert(dependent_lists[object], dependent)
    return true
  end

  -- Record a dependency from a branch to its enclosing segment that will be activated when the conditional definition
  -- acquires a particular return value. Index it by that return value type and definition.
  local function add_tf_branch_dependency(segment, definition_statement, return_value_type)
    assert(object_index[segment] and object_index[segment.parent_segment] and object_index[definition_statement])
    if tf_branch_dependent_lists[return_value_type] == nil then
      tf_branch_dependent_lists[return_value_type], tf_branch_dependent_indexes[return_value_type] = {}, {}
    end
    local segment_lists = tf_branch_dependent_lists[return_value_type]
    local segment_indexes = tf_branch_dependent_indexes[return_value_type]
    if segment_lists[definition_statement] == nil then
      segment_lists[definition_statement], segment_indexes[definition_statement] = {}, {}
    end
    if segment_indexes[definition_statement][segment] == nil then
      segment_indexes[definition_statement][segment] = true
      table.insert(segment_lists[definition_statement], segment)
    end
  end

  -- Record an object whose return-value estimates may be strengthened.
  local function add_object(object)
    if object_index[object] then
      return
    end
    for _, return_value_type in ipairs(return_value_types) do
      assert(object[return_value_type] ~= nil)
    end
    object_index[object] = true
    table.insert(object_list, object)
    if object.type == REPLACEMENT_TEXT then
      for _, parent_statement in ipairs(object.parent_statements) do
        add_dependency(object, parent_statement)
      end
    end
  end

  -- Record all function (variant) definitions.
  for statement in get_function_definitions() do
    add_object(statement)
  end

  -- Record dependencies between function (variant) definitions.
  for statement in get_function_definitions() do
    if (
      statement.type == FUNCTION_VARIANT_DEFINITION or
      statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
    ) then
      -- Propagate estimates from potential base function definitions.
      local has_base_function_definitions = false
      for other_statement in get_function_definitions_for(statement) do
        add_dependency(other_statement, statement)
        has_base_function_definitions = true
      end
      if not has_base_function_definitions or states.results.unresolved_return_value_dependency_index[statement] then
        -- If any potential base definition cannot be resolved to a function, conservatively allow all return values.
        for _, return_value_type in ipairs(return_value_types) do
          statement[return_value_type] = true
        end
      end
    end
  end

  -- Initialize the reachable alternatives of every statement with branches. If any static alternatives remain or if no
  -- dynamic correspondence is known, both truth values are possible. Also preserve both alternatives if some definitions
  -- are not represented by dynamic branch edges, even when no explicit static branch edges could be drawn.
  -- Otherwise, start with no reachable alternatives.
  local reachable_tf_branch_subtypes = {}
  states.results.reachable_tf_branch_subtypes = reachable_tf_branch_subtypes

  -- Record dependencies from branch segments to their enclosing segments. A dynamic branch contributes a return value only
  -- if its conditional definition can return the truth value needed to enter that branch. In contrast, a static alternative
  -- is potentially executable without any such evidence.
  for segment in get_tf_branches() do
    assert(segment.parent_segment ~= nil and segment.parent_statements ~= nil)
    add_object(segment)
    add_object(segment.parent_segment)
    local return_value_type = get_tf_branch_return_value_type(segment)
    for _, statement in ipairs(segment.parent_statements) do
      local correspondences = tf_branch_correspondence_index[statement]
      local has_static_alternatives = correspondences == nil or static_tf_branch_statement_index[statement]
        or states.results.incomplete_tf_branch_statement_index[statement]
      if reachable_tf_branch_subtypes[statement] == nil then
        if has_static_alternatives then
          reachable_tf_branch_subtypes[statement] = {
            [T_BRANCH] = true,
            [F_BRANCH] = true,
          }
        else
          reachable_tf_branch_subtypes[statement] = {}
        end
      end
      if has_static_alternatives then
        add_dependency(segment, segment.parent_segment)
      else
        for _, correspondence in ipairs(correspondences) do
          add_tf_branch_dependency(segment, correspondence.definition_statement, return_value_type)
        end
      end
    end
  end

  -- Record function calls and their dependencies.
  for segment, statement in get_function_calls() do
    add_object(segment)

    -- Propagate estimates from potential function definitions to calling segments.
    local has_function_definitions = false
    for other_statement in get_function_definitions_for(statement) do
      if not other_statement.is_conditional then
        add_dependency(other_statement, segment)
      end
      has_function_definitions = true
    end
    if (not has_function_definitions or states.results.unresolved_return_value_dependency_index[statement])
        and may_return_outside_tf_branches(segment, statement) then
      for _, return_value_type in ipairs(return_value_types) do
        segment[return_value_type] = true
      end
    end
  end

  -- Use an independent worklist for each return value type and a worklist of the types with pending work.
  local changed_object_lists, changed_return_value_type_list = {}, {}

  -- Enqueue an object whose estimate of the given return value type newly became positive. Create and schedule the
  -- corresponding worklist if it is not already scheduled or being processed.
  local function enqueue_changed_object(object, return_value_type)
    if changed_object_lists[return_value_type] == nil then
      changed_object_lists[return_value_type] = {}
      table.insert(changed_return_value_type_list, return_value_type)
    end
    table.insert(changed_object_lists[return_value_type], object)
  end

  -- Enqueue the positive estimates.
  for _, return_value_type in ipairs(return_value_types) do
    for _, object in ipairs(object_list) do
      if object[return_value_type] then
        enqueue_changed_object(object, return_value_type)
      end
    end
  end

  -- Strengthen a dependent's estimate of a particular return value.
  local function propagate_return_value(object, dependent, return_value_type)
    if object[return_value_type] and not dependent[return_value_type] then
      dependent[return_value_type] = true
      enqueue_changed_object(dependent, return_value_type)
    end
  end

  -- Activate the branch dependencies enabled by a newly discovered truth value. When a dependency is added, immediately
  -- propagate all existing positive estimates along it, since their worklist entries may already have been processed.
  local function activate_tf_branch_dependencies(definition_statement, return_value_type)
    local segment_lists = tf_branch_dependent_lists[return_value_type]
    if segment_lists == nil then
      return
    end
    for _, segment in ipairs(segment_lists[definition_statement] or {}) do
      local parent_segment = segment.parent_segment
      if add_dependency(segment, parent_segment) then
        for _, other_return_value_type in ipairs(return_value_types) do
          propagate_return_value(segment, parent_segment, other_return_value_type)
        end
      end
    end
  end

  -- Process the positive estimates of one return value type, including any branch dependencies newly enabled by them.
  local function determine_return_values_for_type(return_value_type)
    local changed_object_list = changed_object_lists[return_value_type]
    while #changed_object_list > 0 do
      local object = table.remove(changed_object_list)
      for _, dependent in ipairs(dependent_lists[object] or {}) do
        propagate_return_value(object, dependent, return_value_type)
      end
      activate_tf_branch_dependencies(object, return_value_type)
    end
  end

  -- Resume the independent analyses until no return value type has pending work. Each estimate can only become positive
  -- once, and each branch dependency can only be activated once. A newly activated dependency is evaluated immediately
  -- for all return value types and later visited only when an estimate of its prerequisite becomes positive. Thus the
  -- joint least fixed point is computed in time linear in the number of objects and dependencies for a fixed number of types,
  -- without rescanning the graph, resetting estimates, or admitting unsupported circular return values.
  while #changed_return_value_type_list > 0 do
    local return_value_type = table.remove(changed_return_value_type_list)
    determine_return_values_for_type(return_value_type)
    changed_object_lists[return_value_type] = nil
  end

  -- Having reached the least fixed point, record the reachable alternatives and identify unsupported dynamic branch edges.
  -- Prune both entry and return edges, including direct returns for implicit or unrepresented branches. Do not remove any
  -- static alternatives, function call edges, or reaching definitions: the reaching definitions algorithm has already finished.
  local pruned_dynamic_edge_index = {}
  for _, correspondence in ipairs(tf_branch_correspondence_list) do
    local reachable_subtypes = reachable_tf_branch_subtypes[correspondence.statement]
    assert(reachable_subtypes ~= nil)
    local definition_statement = correspondence.definition_statement
    assert(object_index[definition_statement])
    for _, edge in ipairs(correspondence.edges) do
      assert(edge.type == TF_BRANCH or edge.type == TF_BRANCH_RETURN)
      local return_value_type = tf_branch_return_value_types[edge.subtype]
      assert(return_value_type ~= nil)
      if definition_statement[return_value_type] then
        reachable_subtypes[edge.subtype] = true
      else
        pruned_dynamic_edge_index[edge] = true
      end
    end
  end
  for _, state in ipairs(states) do
    local dynamic_edges = state.results.edges and state.results.edges[DYNAMIC]
    if dynamic_edges ~= nil then
      local new_dynamic_edges = {}
      for _, edge in ipairs(dynamic_edges) do
        if pruned_dynamic_edge_index[edge] == nil then
          table.insert(new_dynamic_edges, edge)
        end
      end
      state.results.edges[DYNAMIC] = new_dynamic_edges
    end
  end
end

-- Produce all potentially executable T- and F-branches.
local function get_reachable_tf_branches(states)
  assert(states.results.determined_return_values)
  local reachable_tf_branch_subtypes = states.results.reachable_tf_branch_subtypes
  local segments = get_all_tf_branches(states)
  return function()
    for segment in segments do
      local subtype = get_tf_branch_subtype(segment)
      for _, statement in ipairs(segment.parent_statements) do
        local reachable_subtypes = reachable_tf_branch_subtypes[statement]
        assert(reachable_subtypes ~= nil)
        if reachable_subtypes[subtype] then
          return segment
        end
      end
    end
  end
end

-- Produce all potentially executable T- and F-branches of a conditional statement, and indicate whether an implicit
-- expandable alternative must also be considered.
local function get_reachable_tf_branches_for(states, statement)
  assert(states.results.determined_return_values)
  local branches = get_all_tf_branches_for(states, statement)
  local reachable_subtypes = states.results.reachable_tf_branch_subtypes[statement]
  assert(reachable_subtypes ~= nil)

  -- Filter explicit branches by the remaining alternatives and consider an implicit branch only if it can be entered.
  local segments, represented_subtypes = {}, {}
  for segment in branches do
    local subtype = get_tf_branch_subtype(segment)
    represented_subtypes[subtype] = true
    if reachable_subtypes[subtype] then
      table.insert(segments, segment)
    end
  end
  local has_t_branch = reachable_subtypes[T_BRANCH] ~= nil
  local has_f_branch = reachable_subtypes[F_BRANCH] ~= nil
  local has_implicit_branch = (
    has_t_branch and not represented_subtypes[T_BRANCH] or
    has_f_branch and not represented_subtypes[F_BRANCH]
  )
  local segment_number = 0
  return function()
    segment_number = segment_number + 1
    return segments[segment_number]
  end, has_implicit_branch
end

-- Determine the expandability of function definitions and segments, using function call edges to determine the correspondence
-- between function (variant) definitions and function calls.
local function determine_expandability(states, _, _)
  -- Estimate expandability once for all files in the file group, not just individual files.
  if states.results.determined_expandability ~= nil then
    return
  end
  states.results.determined_expandability = true

  assert(states.results.drew_dynamic_edges)

  return _determine_expandability(
    get_called_function_definitions,
    get_edge_based_function_definitions_for,
    get_reachable_function_calls,
    get_edge_based_function_calls_for,
    get_reachable_tf_branches,
    get_reachable_tf_branches_for,
    states
  )
end

-- Report any issues related to the expandability analysis.
local function report_expandability_issues(states, file_number, _)
  local state = states[file_number]

  local content = state.content
  local results = state.results
  local issues = state.issues

  -- Report unexpandable or restricted-expandable boolean expressions.
  for _, segment in ipairs(results.segment_type_index[BOOLEAN_EXPRESSION] or {}) do
    local segment_estimate = segment.expandability:get_estimate(BOOLEAN_EXPRESSION)
    if not segment_estimate.maybe_fully_expandable then
      local part_number = segment.location.part_number
      local tokens = results.tokens[part_number]
      local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

      local token_range = segment.transformed_tokens.token_range
      local byte_range = token_range_to_byte_range(token_range)
      local context = format_expandability_reason(segment, BOOLEAN_EXPRESSION, "not_fully_expandable_reason")
      issues:add("e508", "unexpandable or restricted-expandable boolean expression", byte_range, context)
    end
  end

  -- Report unexpandable functions defined as unprotected.
  for _, statement_location in ipairs(states.results.csname_use.unprotected_function_definition_lists[file_number] or {}) do
    local statement = get_statement_from_location(states, statement_location)
    local expandability_type, statement_estimate = statement.expandability:get_most_optimistic_estimate()
    if not statement_estimate.maybe_restricted_expandable then
      local segment = statement_location.chunk.segment
      local part_number = segment.location.part_number
      local tokens = results.tokens[part_number]

      local call_range_to_token_range = get_call_range_to_token_range(segment.calls, #tokens)
      local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

      local token_range = call_range_to_token_range(statement.call_range)
      local byte_range = token_range_to_byte_range(token_range)

      local initial_csname = statement.defined_csname.transcript
      local context = format_expandability_reason(statement, expandability_type, "not_restricted_expandable_reason", initial_csname)
      issues:add("w512", "defined an unexpandable function as unprotected", byte_range, context)
    end
  end
end

-- Report any issues related to the return-value analysis.
local function report_return_value_issues(states, file_number, _)
  local state = states[file_number]

  local content = state.content
  local results = state.results
  local issues = state.issues

  for segment_number, segment in ipairs(results.direct_conditional_function_definitions.segments) do
    local statement = results.direct_conditional_function_definitions.statements[segment_number]
    local part_number = segment.location.part_number
    local tokens = results.tokens[part_number]

    local call_range_to_token_range = get_call_range_to_token_range(segment.calls, #tokens)
    local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

    if not statement.maybe_returns_true and not statement.maybe_returns_false then
      local token_range = call_range_to_token_range(statement.call_range)
      local byte_range = token_range_to_byte_range(token_range)
      local context = format_csname(statement.defined_csname.transcript)
      issues:add("e513", "conditional function with no return value", byte_range, context)
    end
  end

  -- Report comparison code that cannot return either sorting result.
  for _, segment in ipairs(results.segment_type_index[COMPARISON_CODE] or {}) do
    if not segment.maybe_returns_same and not segment.maybe_returns_swapped then
      local part_number = segment.location.part_number
      local tokens = results.tokens[part_number]
      local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

      local token_range = segment.transformed_tokens.outer_token_range
      local byte_range = token_range_to_byte_range(token_range)
      issues:add("e514", "comparison code with no return value", byte_range)
    end
  end
end

-- For each segment, determine the minimum reaching nesting depth from other segments.
local function determine_min_reaching_nesting_depth(states, _, _)
  -- Determine the minimum reaching nesting depth once for all files in the file group, not just individual files.
  if states.results.determined_min_reaching_nesting_depth ~= nil then
    return
  end
  states.results.determined_min_reaching_nesting_depth = true

  local changed_segment_list, changed_segment_index = {}, {}

  -- Add a changed segment on the top of the stack.
  local function add_changed_segment(segment)
    if changed_segment_index[segment] == nil then
      table.insert(changed_segment_list, segment)
      changed_segment_index[segment] = true
    end
  end

  -- Pop a changed segment off the top of stack.
  local function pop_changed_segment()
    local segment = table.remove(changed_segment_list)
    changed_segment_index[segment] = nil
    return segment
  end

  -- Collect all segments with incoming or outgoing edges and index all these edges.
  local incoming_edge_index, outgoing_edge_index = {}, {}
  for _, state in ipairs(states) do
    -- Skip statements from files in the current file group that haven't reached the flow analysis.
    if state.results.stopped_early then
      goto next_file
    end
    local edge_category_list = {}
    for edge_category, _ in pairs(state.results.edges or {}) do
      table.insert(edge_category_list, edge_category)
    end
    table.sort(edge_category_list)
    for _, edge_category in ipairs(edge_category_list) do
      local edges = state.results.edges[edge_category]
      for _, edge in ipairs(edges) do
        -- Collect the segments with incoming or outgoing edges.
        for _, segment in ipairs({edge.from.chunk.segment, edge.to.chunk.segment}) do
          add_changed_segment(segment)
        end
        -- Index the edges.
        for _, segments_and_edge_index in ipairs({
              {edge.to.chunk.segment, edge.from.chunk.segment, incoming_edge_index},
              {edge.from.chunk.segment, edge.to.chunk.segment, outgoing_edge_index},
            }) do
          local from_segment, to_segment, edge_index = table.unpack(segments_and_edge_index)
          if edge_index[from_segment] == nil then
            edge_index[from_segment] = {}
          end
          if edge_index[from_segment][to_segment] == nil then
            table.insert(edge_index[from_segment], to_segment)
            edge_index[from_segment][to_segment] = true
          end
        end
      end
    end
    ::next_file::
  end

  -- Iterate over the changed statements until convergence.
  while #changed_segment_list > 0 do
    -- Pick a sedgment from the stack of changed segments.
    local segment = pop_changed_segment()

    -- Determine the incoming minimum reaching nesting depth.
    local min_reaching_nesting_depth = segment.min_reaching_nesting_depth
    for _, incoming_segment in ipairs(incoming_edge_index[segment] or {}) do
      min_reaching_nesting_depth = math.min(min_reaching_nesting_depth, incoming_segment.min_reaching_nesting_depth)
    end

    -- Update the current minimum reaching nesting depth.
    if min_reaching_nesting_depth < segment.min_reaching_nesting_depth then
      segment.min_reaching_nesting_depth = min_reaching_nesting_depth
      -- If there was an update, mark all outgoing segments as changed.
      for _, outgoing_segment in ipairs(outgoing_edge_index[segment] or {}) do
        add_changed_segment(outgoing_segment)
      end
    end
  end
end

-- Report any issues related to the reaching definition analysis.
local function report_reaching_definition_issues(states, main_file_number, options)
  local state = states[main_file_number]

  local issues = state.issues

  local expl3_well_known_csname = parsers.expl3_well_known_csname(options, state.pathname)

  for _, segment in ipairs(state.results.segments or {}) do
    local part_number = segment.location.part_number
    local tokens = state.results.tokens[part_number]
    local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #state.content)
    for _, chunk in ipairs(segment.chunks or {}) do
      local call_range_to_token_range = get_call_range_to_token_range(chunk.segment.calls, #tokens)
      for macro_statement_number, macro_statement in chunk.statement_range:enumerate(segment.macro_statements) do
        -- Skip uninteresting macro statements that would have been skipped during the analysis.
        if not _is_interesting(REACHING_DECLARATION, states, chunk, macro_statement_number)
            and not _is_interesting(REACHING_DEFINITION, states, chunk, macro_statement_number) then
          goto next_macro_statement
        end
        -- Report issues with function (variant) (un)definitions.
        if macro_statement.type == FUNCTION_AND_VARIABLE_DEFINITIONS or macro_statement.type == VARIABLE_DECLARATION then
          for statement_number, statement in ipairs(macro_statement.statements or {macro_statement}) do
            assert(not is_macro_statement(statement))
            if statement.confidence ~= DEFINITELY then
              goto next_statement
            end

            -- Get the byte range of the current statement.
            local function get_byte_range()
              local token_range = call_range_to_token_range(statement.call_range)
              local byte_range = token_range_to_byte_range(token_range)

              return byte_range
            end

            -- Iterate over reaching definitions for a given control sequence name that reach or originate from the current statement.
            local function iterate_reaching_definitions(reaching_definition_type, csname)
              return _iterate_reaching_definitions(
                reaching_definition_type,
                states,
                chunk,
                macro_statement_number,
                statement_number,
                csname
              )
            end

            -- Determine whether there are any definite definitions for a given control sequence name that reach the current statement.
            local function any_reaching(reaching_definition_type, csname, check_definition)
              for definition in iterate_reaching_definitions(reaching_definition_type, csname) do
                assert(definition.csname == csname)
                if check_definition ~= nil then
                  local other_statement = get_statement(
                    states,
                    definition.chunk,
                    definition.macro_statement_number,
                    definition.statement_number
                  )
                  if check_definition(definition, other_statement) then
                    return true
                  else
                    goto next_definition
                  end
                else
                  return true
                end
                ::next_definition::
              end
            end

            if (
                  statement.type == FUNCTION_DEFINITION and not statement.maybe_redefinition or
                  statement.type == FUNCTION_VARIANT_DEFINITION
                ) and statement.defined_csname.type == TEXT then
              local defined_csname = statement.defined_csname.payload
              if any_reaching(
                    REACHING_DEFINITION,
                    defined_csname,
                    function(definition, other_statement)
                      return definition.confidence == DEFINITELY and
                        statement ~= other_statement and  -- a definition is reached by itself, not a redefinition
                        (
                          other_statement.type == FUNCTION_DEFINITION and not other_statement.maybe_redefinition or
                          other_statement.type == FUNCTION_VARIANT_DEFINITION
                        )
                    end
                  ) then
                local formatted_csname = format_csname(defined_csname)
                local byte_range = get_byte_range()

                -- Report a multiply defined function.
                if statement.type == FUNCTION_DEFINITION then
                  issues:add("e500", "multiply defined function", byte_range, formatted_csname)
                -- Report a multiply defined function variant.
                elseif statement.type == FUNCTION_VARIANT_DEFINITION then
                  issues:add("w501", "multiply defined function variant", byte_range, formatted_csname)
                else
                  error('Unexpected statement type "' .. statement.type .. '"')
                end
              end
            end

            -- For the following issues, only consider statements reachable from top-level code.
            -- Otherwise, the statements are part of either dead code or library functions and we can't accurately
            -- determine their reaching definitions.
            if segment.min_reaching_nesting_depth > 1 then
              goto next_macro_statement
            end

            if (
                  statement.type == FUNCTION_VARIANT_DEFINITION or
                  statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
                ) and statement.base_csname.type == TEXT then
              local base_csname = statement.base_csname.payload
              if lpeg.match(expl3_well_known_csname, base_csname) == nil and
                  not any_reaching(REACHING_DEFINITION, base_csname) then
                local formatted_csname = format_csname(base_csname)
                local byte_range = get_byte_range()

                -- Report function variants for an undefined function.
                if statement.type == FUNCTION_VARIANT_DEFINITION then
                  issues:add("e504", "function variant for an undefined function", byte_range, formatted_csname)
                -- Report indirect function definitions from an undefined function.
                elseif statement.type == FUNCTION_DEFINITION then
                  assert(statement.subtype == FUNCTION_DEFINITION_INDIRECT)
                  issues:add("e506", "indirect function definition from an undefined function", byte_range, formatted_csname)
                else
                  error('Unexpected statement type "' .. statement.type .. '" and subtype "' .. statement.subtype .. '"')
                end
              end
            end

            -- Report setting a function before definition.
            if statement.type == FUNCTION_DEFINITION and not statement.maybe_definition and statement.maybe_redefinition and
                statement.defined_csname.type == TEXT then
              local defined_csname = statement.defined_csname.payload
              if lpeg.match(expl3_well_known_csname, defined_csname) == nil and
                  not any_reaching(REACHING_DEFINITION, defined_csname) then
                local formatted_csname = format_csname(defined_csname)
                local byte_range = get_byte_range()
                issues:add("w507", "setting a function before definition", byte_range, formatted_csname)
              end
            end

            if (
                  (statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)
                    and statement.is_private and statement.call_segments ~= nil
                    and states.results.csname_definition_in_edge_index[statement] == nil or
                  statement.type == VARIABLE_DECLARATION and statement.use_segments ~= nil
                    and states.results.csname_declaration_in_edge_index[statement] == nil
                ) then
              local call_or_use_segments, defined_or_declared_csname
              if statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION then
                call_or_use_segments = statement.call_segments
                defined_or_declared_csname = statement.defined_csname
              else
                assert(statement.type == VARIABLE_DECLARATION)
                call_or_use_segments = statement.use_segments
                defined_or_declared_csname = statement.declared_csname
              end
              assert(#call_or_use_segments > 0)
              assert(defined_or_declared_csname.type == TEXT)
              local all_calls_or_use_reached_flow_analysis_and_are_top_level_reachable = true
              for _, call_or_use_segment in ipairs(call_or_use_segments) do
                if (
                      -- Only consider function (variant) definitions / variable declarations with calls/uses reachable from
                      -- top-level code. Otherwise, the calls/uses are part of either dead code or library functions and we can't
                      -- accurately determine their reaching definitions.
                      call_or_use_segment.min_reaching_nesting_depth > 1 or
                      -- Do not consider function (variant) definitions / variable declarations calls/uses in files that did not
                      -- reach the flow analysis.
                      states[call_or_use_segment.location.file_number].results.stopped_early
                    ) then
                  all_calls_or_use_reached_flow_analysis_and_are_top_level_reachable = false
                  break
                end
              end
              if all_calls_or_use_reached_flow_analysis_and_are_top_level_reachable then
                local formatted_csname = format_csname(defined_or_declared_csname.payload)
                local byte_range = get_byte_range()

                -- Report unused private function definitions.
                if statement.type == FUNCTION_DEFINITION then
                  issues:add("w502", "unused private function", byte_range, formatted_csname)
                -- Report unused private function variant definitions.
                elseif statement.type == FUNCTION_VARIANT_DEFINITION then
                  issues:add("w503", "unused private function variant", byte_range, formatted_csname)
                -- Report unused variable or constant declarations.
                elseif statement.type == VARIABLE_DECLARATION then
                  issues:add("w517", "unused variable or constant", byte_range, formatted_csname)
                else
                  error('Unexpected statement type "' .. statement.type .. '"')
                end
              end
            end

            ::next_statement::
          end
        -- Report calling an undefined function.
        elseif macro_statement.type == FUNCTION_CALL then
          local statement_number, statement = macro_statement_number, macro_statement
          assert(not is_macro_statement(statement))

          -- Only consider function calls reachable from top-level code. Otherwise, the calls are part of either dead code
          -- or library functions and we can't accurately determine their reaching definitions.
          if segment.min_reaching_nesting_depth > 1 then
            goto next_macro_statement
          end
          if statement.confidence ~= DEFINITELY then
            goto next_macro_statement
          end
          if not is_well_behaved(statement) then
            goto next_macro_statement
          end
          assert(statement.used_csname.type == TEXT)

          -- Get the byte range of the current statement.
          local function get_byte_range()
            local token_range = call_range_to_token_range(statement.call_range)
            local byte_range = token_range_to_byte_range(token_range)

            return byte_range
          end

          assert(statement.definition_file_numbers ~= nil)
          assert(#statement.definition_file_numbers > 0)
          local all_definitions_reached_flow_analysis = true
          for _, file_number in ipairs(statement.definition_file_numbers) do
            -- Do not check statements with definitions in files that did not reach the flow analysis.
            if states[file_number].results.stopped_early then
              all_definitions_reached_flow_analysis = false
              break
            end
          end
          if all_definitions_reached_flow_analysis then
            local edge_indexes = states.results.edge_indexes[REACHING_DEFINITION]
            if edge_indexes.function_call_out[chunk] == nil or edge_indexes.function_call_out[chunk][statement_number] == nil then
              if states.results.elided_csname_use_out_edge_index[statement] == nil then
                local formatted_csname = format_csname(statement.used_csname.payload)
                local byte_range = get_byte_range()
                issues:add("e505", "calling an undefined function", byte_range, formatted_csname)
              end
            else
              assert(#edge_indexes.function_call_out[chunk][statement_number] > 0)
            end
          end
        end
        ::next_macro_statement::
      end
    end
  end
end

return {
  edge_types = edge_types,
  is_confused = is_confused,
  name = "flow analysis",
  outputs = {
    file_local = {
      "edges",
    },
    group_wide = {
      "num_inner_loops",
      "num_outer_loops",
    },
  },
  substeps = {
    merge_statements,
    collect_chunks,
    draw_file_local_static_edges,
    draw_group_wide_static_edges,
    draw_group_wide_dynamic_edges,
    determine_return_values,
    determine_expandability,
    report_expandability_issues,
    report_return_value_issues,
    determine_min_reaching_nesting_depth,
    report_reaching_definition_issues,
  },
}
