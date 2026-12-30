-- The semantic analysis step of static analysis determines the meaning of the different function calls.

local empty_iterator = require("explcheck-utils").empty_iterator
local new_expandability = require("explcheck-expandability").new_expandability
local lexical_analysis = require("explcheck-lexical-analysis")
local syntactic_analysis = require("explcheck-syntactic-analysis")
local _format_expandability_reason = require("explcheck-format").format_expandability_reason
local get_option = require("explcheck-config").get_option
local ranges = require("explcheck-ranges")
local parsers = require("explcheck-parsers")

local get_token_range_to_byte_range = lexical_analysis.get_token_range_to_byte_range
local is_token_simple = lexical_analysis.is_token_simple
local token_types = lexical_analysis.token_types
local format_csname = lexical_analysis.format_csname

local _is_latex3_function_expandable = syntactic_analysis.is_latex3_function_expandable
local extract_text_from_tokens = syntactic_analysis.extract_text_from_tokens

local CONTROL_SEQUENCE = token_types.CONTROL_SEQUENCE
local CHARACTER = token_types.CHARACTER

local new_range = ranges.new_range
local range_flags = ranges.range_flags

local EXCLUSIVE = range_flags.EXCLUSIVE
local INCLUSIVE = range_flags.INCLUSIVE
local MAYBE_EMPTY = range_flags.MAYBE_EMPTY

local expandability_reason_types = syntactic_analysis.expandability_reason_types
local expansion_context_types = syntactic_analysis.expansion_context_types
local return_value_types = syntactic_analysis.return_value_types
local call_types = syntactic_analysis.call_types
local csname_origins = syntactic_analysis.csname_origins
local segment_types = syntactic_analysis.segment_types
local segment_subtypes = syntactic_analysis.segment_subtypes

local add_segment = syntactic_analysis.add_segment
local get_call_range_to_token_range = syntactic_analysis.get_call_range_to_token_range
local transform_replacement_text_tokens = syntactic_analysis.transform_replacement_text_tokens

local AS_WRITTEN = csname_origins.AS_WRITTEN
local TEX_PRIMITIVE = csname_origins.TEX_PRIMITIVE

local CALL = call_types.CALL
local OTHER_TOKENS = call_types.OTHER_TOKENS
local STANDALONE_VARIABLE = call_types.STANDALONE_VARIABLE

local BOOLEAN_EXPRESSION = segment_types.BOOLEAN_EXPRESSION
local COMPARISON_CODE = segment_types.COMPARISON_CODE
local TF_TYPE_ARGUMENTS = segment_types.TF_TYPE_ARGUMENTS

local T_TYPE_ARGUMENTS = segment_subtypes.TF_TYPE_ARGUMENTS.T_TYPE_ARGUMENTS
local F_TYPE_ARGUMENTS = segment_subtypes.TF_TYPE_ARGUMENTS.F_TYPE_ARGUMENTS

local new_segment_types = {
  REPLACEMENT_TEXT = "function definition replacement text",
}

local REPLACEMENT_TEXT = new_segment_types.REPLACEMENT_TEXT

assert(CALL == expandability_reason_types.CALL)
local CSNAME = expandability_reason_types.CSNAME

local new_expandability_reason_types = {
  STATEMENT = "statement",
  SEGMENT = "segment",
}

local STATEMENT = new_expandability_reason_types.STATEMENT
local SEGMENT = new_expandability_reason_types.SEGMENT

assert(BOOLEAN_EXPRESSION == expansion_context_types.BOOLEAN_EXPRESSION)
assert(COMPARISON_CODE == expansion_context_types.COMPARISON_CODE)

local lpeg = require("lpeg")

local statement_types = {
  FUNCTION_CALL = "function call",
  FUNCTION_DEFINITION = "function definition",
  FUNCTION_UNDEFINITION = "function undefinition",
  FUNCTION_VARIANT_DEFINITION = "function variant definition",
  VARIABLE_DECLARATION = "variable declaration",
  VARIABLE_DEFINITION = "variable or constant definition",
  VARIABLE_USE = "variable or constant use",
  MESSAGE_DEFINITION = "message definition",
  MESSAGE_USE = "message use",
  CONDITIONAL_FUNCTION_RETURN = "conditional function return",
  SORT_RETURN = "sort return",
  OTHER_STATEMENT = "other statement",
  OTHER_TOKENS = OTHER_TOKENS,
}

local FUNCTION_CALL = statement_types.FUNCTION_CALL
local FUNCTION_DEFINITION = statement_types.FUNCTION_DEFINITION
local FUNCTION_UNDEFINITION = statement_types.FUNCTION_UNDEFINITION
local FUNCTION_VARIANT_DEFINITION = statement_types.FUNCTION_VARIANT_DEFINITION

local VARIABLE_DECLARATION = statement_types.VARIABLE_DECLARATION
local VARIABLE_DEFINITION = statement_types.VARIABLE_DEFINITION
local VARIABLE_USE = statement_types.VARIABLE_USE

local MESSAGE_DEFINITION = statement_types.MESSAGE_DEFINITION
local MESSAGE_USE = statement_types.MESSAGE_USE

local CONDITIONAL_FUNCTION_RETURN = statement_types.CONDITIONAL_FUNCTION_RETURN
local SORT_RETURN = statement_types.SORT_RETURN

local OTHER_STATEMENT = statement_types.OTHER_STATEMENT
assert(OTHER_TOKENS == statement_types.OTHER_TOKENS)

local statement_subtypes = {
  FUNCTION_DEFINITION = {
    DIRECT = "direct " .. FUNCTION_DEFINITION,
    INDIRECT = "indirect " .. FUNCTION_DEFINITION,
  },
  VARIABLE_DEFINITION = {
    DIRECT = "direct " .. VARIABLE_DEFINITION,
    INDIRECT = "indirect " .. VARIABLE_DEFINITION,
  },
  CONDITIONAL_FUNCTION_RETURN = {
    TRUE = "true " .. CONDITIONAL_FUNCTION_RETURN,
    FALSE = "false " .. CONDITIONAL_FUNCTION_RETURN,
  },
  SORT_RETURN = {
    SAME = "same " .. SORT_RETURN,
    SWAPPED = "swapped " .. SORT_RETURN,
  },
  OTHER_TOKENS = {
    SIMPLE = "block of other simple tokens",
    COMPLEX = "block of other complex tokens",
  },
}

local FUNCTION_DEFINITION_DIRECT = statement_subtypes.FUNCTION_DEFINITION.DIRECT
local FUNCTION_DEFINITION_INDIRECT = statement_subtypes.FUNCTION_DEFINITION.INDIRECT

local VARIABLE_DEFINITION_DIRECT = statement_subtypes.VARIABLE_DEFINITION.DIRECT
local VARIABLE_DEFINITION_INDIRECT = statement_subtypes.VARIABLE_DEFINITION.INDIRECT

local CONDITIONAL_FUNCTION_RETURN_TRUE = statement_subtypes.CONDITIONAL_FUNCTION_RETURN.TRUE
local CONDITIONAL_FUNCTION_RETURN_FALSE = statement_subtypes.CONDITIONAL_FUNCTION_RETURN.FALSE

local SORT_RETURN_SAME = statement_subtypes.SORT_RETURN.SAME
local SORT_RETURN_SWAPPED = statement_subtypes.SORT_RETURN.SWAPPED

local OTHER_TOKENS_SIMPLE = statement_subtypes.OTHER_TOKENS.SIMPLE
local OTHER_TOKENS_COMPLEX = statement_subtypes.OTHER_TOKENS.COMPLEX

local statement_confidences = {
  DEFINITELY = 1,
  MAYBE = 0.5,
  NONE = 0,
}

local DEFINITELY = statement_confidences.DEFINITELY
local MAYBE = statement_confidences.MAYBE
local NONE = statement_confidences.NONE

local name_types = {
  TEXT = "direct text representation of a control sequence / message name or its part, usually paired with confidence DEFINITELY",
  PATTERN = "a PEG pattern that recognizes different control sequence / message names or their parts, usually paired with confidence MAYBE"
}

local TEXT = name_types.TEXT
local PATTERN = name_types.PATTERN

-- Determine whether an expl3 type is a subtype of another type.
local function is_subtype(subtype, supertype)
  if subtype == supertype then
    return true
  elseif (subtype == "str" or subtype == "clist") and supertype == "tl" then
    return true
  elseif (subtype == "ior" or subtype == "iow") and supertype == "int" then
    return true
  -- Without tracking the data flow, we can't distinguish between h?box and v?box, we just know !(hbox <= vbox) and !(vbox <= hbox).
  elseif subtype:sub(-3) == "box" and supertype:sub(-3) == "box" and math.min(#subtype, #supertype) == 3 then
    return true
  -- Without tracking the data flow, we can't distinguish between h?coffin and v?coffin, we just know !(hcoffin <= vcoffin)
  -- and !(vcoffin <= hcoffin).
  elseif subtype:sub(-6) == "coffin" and supertype:sub(-6) == "coffin" and math.min(#subtype, #supertype) == 6 then
    return true
  else
    return false
  end
end

-- Determine whether an expl3 type can perhaps be used by a function of another type.
local function is_maybe_compatible_type(first_type, second_type)
  return is_subtype(first_type, second_type) or is_subtype(second_type, first_type)
end

-- Determine the type of a span of tokens as either "simple text" [1, p. 383] with no expected side effects or
-- a more complex material that may have side effects and presents a boundary between chunks of well-understood
-- expl3 statements.
--
--  [1]: Donald Ervin Knuth. 1986. TeX: The Program. Addison-Wesley, USA.
--
local function classify_tokens(tokens, token_range)
  for _, token in token_range:enumerate(tokens) do
    if not is_token_simple(token) then
      return OTHER_TOKENS_COMPLEX, NONE  -- context material
    end
  end
  return OTHER_TOKENS_SIMPLE, DEFINITELY  -- simple material
end

-- Determine whether the semantic analysis step is too confused by the results
-- of the previous steps to run.
local function is_confused(pathname, results, options)
  local format_percentage = require("explcheck-format").format_percentage
  local evaluation = require("explcheck-evaluation")
  local count_tokens = evaluation.count_tokens
  local num_tokens = count_tokens(results)
  assert(num_tokens ~= nil)
  assert(results.tokens ~= nil and results.segments ~= nil)
  local num_other_complex_tokens = 0
  for _, segment in ipairs(results.segments) do
    assert(segment.calls ~= nil)
    local part_tokens = results.tokens[segment.location.part_number]
    for _, call in ipairs(segment.calls) do
      if call.type == OTHER_TOKENS then
        for _, token in call.token_range:enumerate(part_tokens) do
          if not is_token_simple(token) then
            num_other_complex_tokens = num_other_complex_tokens + 1
          end
        end
      end
    end
  end
  if num_tokens > 0 then
    local other_complex_token_ratio = num_other_complex_tokens / num_tokens
    local min_other_complex_tokens_count = get_option('min_other_complex_tokens_count', options, pathname)
    local min_other_complex_tokens_ratio = get_option('min_other_complex_tokens_ratio', options, pathname)
    if num_other_complex_tokens >= min_other_complex_tokens_count and other_complex_token_ratio >= min_other_complex_tokens_ratio then
      local reason = string.format(
        "too much complex material (%s >= %s) wasn't recognized as calls",
        format_percentage(100.0 * other_complex_token_ratio),
        format_percentage(100.0 * min_other_complex_tokens_ratio)
      )
      return true, reason
    end
  end
  return false
end

-- Convert tokens from a range into a PEG pattern.
local function extract_pattern_from_tokens(token_range, transformed_tokens, map_forward)
  -- First, extract subpatterns and text transcripts for the simple material.
  local subpatterns, subpattern, transcripts, num_simple_tokens = {}, parsers.success, {}, 0
  local previous_token, previous_token_was_simple = nil, true
  for _, token in token_range:enumerate(transformed_tokens, map_forward) do
    if previous_token ~= nil and previous_token.type == CHARACTER and previous_token.catcode == 6 and  -- parameter
        token.type == CHARACTER and lpeg.match(parsers.decimal_digit, token.payload) then  -- followed by a digit
      assert(not previous_token_was_simple)  -- likely an unrecognized argument in a replacement text, treat it as such
    elseif is_token_simple(token) then  -- simple material
      subpattern = subpattern * lpeg.P(token.payload)
      table.insert(transcripts, token.payload)
      num_simple_tokens = num_simple_tokens + 1
      previous_token_was_simple = true
    else  -- complex material
      if previous_token_was_simple then
        table.insert(subpatterns, subpattern)
        subpattern = parsers.success
        table.insert(transcripts, "*")
      end
      previous_token_was_simple = false
    end
    previous_token = token
  end
  if previous_token_was_simple then
    table.insert(subpatterns, subpattern)
  end
  local transcript = table.concat(transcripts)
  -- Next, build up the pattern from the back, simulating lazy `.*?` using negative lookaheads.
  local subpattern_separators = {}
  for subpattern_number = #subpatterns, 2, -1 do
    local rest = subpatterns[subpattern_number]
    for separator_number = 1, #subpattern_separators do
      rest = rest * subpattern_separators[#subpattern_separators - separator_number + 1]
      rest = rest * subpatterns[subpattern_number + separator_number]
    end
    local separator = (parsers.any - #rest)^0
    table.insert(subpattern_separators, separator)
  end
  local pattern = parsers.success
  for subpattern_number = 1, #subpatterns do
    pattern = pattern * subpatterns[subpattern_number]
    if subpattern_number < #subpatterns then
      pattern = pattern * subpattern_separators[#subpattern_separators - subpattern_number + 1]
    elseif not previous_token_was_simple then
      pattern = pattern * parsers.any^0
    end
  end
  return pattern, transcript, num_simple_tokens
end

-- Try and convert tokens from a range into a csname.
local function _extract_name_from_tokens(options, pathname, token_range, transformed_tokens, map_forward)
  local text = extract_text_from_tokens(token_range, transformed_tokens, map_forward)
  local csname
  if text ~= nil then  -- simple material
    csname = {
      payload = text,
      transcript = text,
      type = TEXT
    }
  else  -- complex material
    local pattern, transcript, num_simple_tokens = extract_pattern_from_tokens(token_range, transformed_tokens, map_forward)
    if num_simple_tokens < get_option("min_simple_tokens_in_csname_pattern", options, pathname) then  -- too few simple tokens, give up
      return nil
    end
    csname = {
      payload = pattern,
      transcript = transcript,
      type = PATTERN
    }
  end
  return csname
end

-- Split an expl3 control sequence name to a stem and the argument specifiers.
local function parse_expl3_csname(csname)
  if csname.type == TEXT then
    local _, _, csname_stem, argument_specifiers = csname.payload:find("([^:]*):([^:]*)")
    if csname_stem == nil then
      return nil
    else
      return csname_stem, {
        payload = argument_specifiers,
        transcript = argument_specifiers,
        type = TEXT
      }
    end
  elseif csname.type == PATTERN then
    return nil
  else
    error('Unexpected csname type "' .. csname.type .. '"')
  end
end

-- Determine the meaning of function calls, producing statements.
local function collect_statements(states, file_number, options)

  local state = states[file_number]

  local pathname = state.pathname
  local content = state.content
  local issues = state.issues
  local results = state.results

  -- Extract statements from function calls and record them. For all identified function definitions, also record replacement texts.
  local function get_statements(segment)
    assert(segment.location.file_number == file_number)
    local part_number = segment.location.part_number

    local tokens = results.tokens[part_number]

    local calls = segment.calls

    local transformed_tokens = segment.transformed_tokens.tokens
    local first_map_back = segment.transformed_tokens.map_back
    local first_map_forward = segment.transformed_tokens.map_forward

    local statements = {}
    local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

    -- Extract all parameter tokens that appear within a given range of tokens.
    local function extract_parameter_tokens(token_range)
      local parameters = {}
      if #token_range == 0 then  -- empty token range
        return parameters
      end
      local token_number = first_map_forward(token_range:start())
      local transformed_token_range_end = first_map_forward(token_range:stop())
      while token_number <= transformed_token_range_end do
        local token = transformed_tokens[token_number]
        local next_token_number = token_number + 1
        if token.type == CHARACTER and token.catcode == 6 then  -- parameter
          if next_token_number > transformed_token_range_end then  -- not followed by anything, the replacement text is invalid
            break
          end
          local next_token = transformed_tokens[next_token_number]
          if next_token.type == CHARACTER and next_token.catcode == 6 then  -- followed by another parameter
            next_token_number = next_token_number + 1
          elseif next_token.type == CHARACTER and lpeg.match(parsers.decimal_digit, next_token.payload) then  -- followed by a digit
            local parameter_number = tonumber(next_token.payload)
            assert(parameter_number ~= nil)
            local parameter = {
              token_range = new_range(token_number, next_token_number, INCLUSIVE, #transformed_tokens, first_map_back, #tokens),
              number = parameter_number,
            }
            table.insert(parameters, parameter)
            next_token_number = next_token_number + 1
          end
        end
        token_number = next_token_number
      end
      return parameters
    end

    -- Map a token range from the tokens to the transformed tokens.
    local function transform_token_range(token_range)
      return new_range(
        first_map_forward(token_range:start()),
        first_map_forward(token_range:stop()),
        INCLUSIVE + MAYBE_EMPTY,
        #transformed_tokens
      )
    end

    -- Try and convert tokens from an argument into a text.
    local function extract_text_from_argument(argument)
      assert(lpeg.match(parsers.n_type_argument_specifier, argument.specifier) ~= nil)
      return extract_text_from_tokens(argument.token_range, transformed_tokens, first_map_forward)
    end

    -- Try and convert tokens from a range into a csname.
    local function extract_name_from_tokens(token_range)
      return _extract_name_from_tokens(options, pathname, token_range, transformed_tokens, first_map_forward)
    end

    -- Extract the name of a control sequence from a call argument.
    local function extract_csname_from_argument(argument)
      local csname
      if argument.specifier == "N" then
        local csname_token = transformed_tokens[first_map_forward(argument.token_range:start())]
        if csname_token.type ~= CONTROL_SEQUENCE then  -- the N-type argument is not a control sequence, give up
          return nil
        end
        csname = {
          payload = csname_token.payload,
          transcript = csname_token.payload,
          type = TEXT
        }
      elseif argument.specifier == "c" then
        csname = extract_name_from_tokens(argument.token_range)
        if csname == nil then  -- the c-type argument contains complex material, give up
          return nil
        end
      else
        return nil
      end
      assert(csname ~= nil)
      return csname
    end

    -- Determine whether a function is private or public based on its name.
    local function is_function_private(csname)
      if csname.type == TEXT then
        return csname.payload:sub(1, 2) == "__"
      elseif csname.type == PATTERN then
        return csname.transcript:sub(1, 2) == "__"
      else
        error('Unexpected csname type "' .. csname.type .. '"')
      end
    end

    -- Replace the argument specifiers in an expl3 control sequence name.
    local function replace_argument_specifiers(csname_stem, argument_specifiers)
      local csname
      local transcript = string.format("%s:%s", csname_stem, argument_specifiers.transcript)
      if argument_specifiers.type == TEXT then
        csname = {
          payload = string.format("%s:%s", csname_stem, argument_specifiers.payload),
          transcript = transcript,
          type = TEXT
        }
      elseif argument_specifiers.type == PATTERN then
        csname = {
          payload = lpeg.P(csname_stem) * lpeg.P(":") * argument_specifiers.payload,
          transcript = transcript,
          type = PATTERN
        }
      else
        error('Unexpected argument specifiers type "' .. argument_specifiers.type .. '"')
      end
      return csname
    end

    -- Determine the control sequence name of a conditional function given a base control sequence name and a condition.
    local function get_conditional_function_csname(csname_stem, argument_specifiers, condition)
      local csname
      if condition == "p" then  -- predicate function
        local format = "%s_p:%s"
        local transcript = string.format(format, csname_stem, argument_specifiers.transcript)
        if argument_specifiers.type == TEXT then
          csname = {
            payload = string.format(format, csname_stem, argument_specifiers.payload),
            transcript = transcript,
            type = TEXT
          }
        elseif argument_specifiers.type == PATTERN then
          csname = {
            payload = lpeg.P(csname_stem) * lpeg.P("_p:") * argument_specifiers.payload,
            transcript = transcript,
            type = PATTERN
          }
        else
          error('Unexpected argument specifiers type "' .. argument_specifiers.type .. '"')
        end
      elseif condition == "T" then  -- true-branch conditional function
        local format = "%s:%sT"
        local transcript = string.format(format, csname_stem, argument_specifiers.transcript)
        if argument_specifiers.type == TEXT then
          csname = {
            payload = string.format(format, csname_stem, argument_specifiers.payload),
            transcript = transcript,
            type = TEXT
          }
        elseif argument_specifiers.type == PATTERN then
          csname = {
            payload = lpeg.P(csname_stem) * lpeg.P(":") * argument_specifiers.payload * lpeg.P("T"),
            transcript = transcript,
            type = PATTERN
          }
        else
          error('Unexpected argument specifiers type "' .. argument_specifiers.type .. '"')
        end
      elseif condition == "F" then  -- false-branch conditional function
        local format = "%s:%sF"
        local transcript = string.format(format, csname_stem, argument_specifiers.transcript)
        if argument_specifiers.type == TEXT then
          csname = {
            payload = string.format(format, csname_stem, argument_specifiers.payload),
            transcript = transcript,
            type = TEXT
          }
        elseif argument_specifiers.type == PATTERN then
          csname = {
            payload = lpeg.P(csname_stem) * lpeg.P(":") * argument_specifiers.payload * lpeg.P("F"),
            transcript = transcript,
            type = PATTERN
          }
        else
          error('Unexpected argument specifiers type "' .. argument_specifiers.type .. '"')
        end
      elseif condition == "TF" then  -- true-and-false-branch conditional function
        local format = "%s:%sTF"
        local transcript = string.format(format, csname_stem, argument_specifiers.transcript)
        if argument_specifiers.type == TEXT then
          csname = {
            payload = string.format(format, csname_stem, argument_specifiers.payload),
            transcript = transcript,
            type = TEXT
          }
        elseif argument_specifiers.type == PATTERN then
          csname = {
            payload = lpeg.P(csname_stem) * lpeg.P(":") * argument_specifiers.payload * lpeg.P("TF"),
            transcript = transcript,
            type = PATTERN,
          }
        else
          error('Unexpected argument specifiers type "' .. argument_specifiers.type .. '"')
        end
      else
        error('Unexpected condition "' .. condition .. '"')
      end
      return csname
    end

    -- Try and extract a list of conditions in a conditional function (variant) definition.
    -- Together with the conditions, include a measurement of confidence about the correctness of the extracted information.
    local function parse_conditions(argument)
      local conditions

      -- try to determine the list of conditions
      local conditions_text, condition_list
      if argument.specifier ~= "n" then  -- conditions are hidden behind expansion, assume all conditions with lower confidence
        goto unknown_conditions
      end
      conditions_text = extract_text_from_argument(argument)
      if conditions_text == nil then  -- failed to read conditions
        goto unknown_conditions  -- assume all conditions with lower confidence
      end
      condition_list = lpeg.match(parsers.conditions, conditions_text)
      if condition_list == nil then  -- cound not parse conditions, give up
        return nil
      end
      conditions = {}
      for _, condition in ipairs(condition_list) do
        table.insert(conditions, {condition, DEFINITELY})
      end
      goto done_parsing

      ::unknown_conditions::
      -- assume all possible conditions with lower confidence
      conditions = {{"p", MAYBE}, {"T", MAYBE}, {"F", MAYBE}, {"TF", MAYBE}}

      ::done_parsing::
      return conditions
    end

    -- Try and extract a list of variant argument specifiers in a (conditional) function variant definition.
    -- Together with the argument specifiers, include a measurement of confidence about the correctness of the extracted information.
    local function parse_variant_argument_specifiers(csname, argument)
      -- extract the argument specifiers from the csname
      local _, base_argument_specifiers = parse_expl3_csname(csname)
      if base_argument_specifiers == nil or base_argument_specifiers.type ~= TEXT then
        return nil  -- we couldn't parse the csname, give up
      end
      base_argument_specifiers = base_argument_specifiers.payload
      assert(base_argument_specifiers ~= nil)

      local specifiers_token_range = argument.outer_token_range or argument.token_range
      local specifiers_byte_range = token_range_to_byte_range(specifiers_token_range)

      local variant_argument_specifiers

      -- try to determine all sets of variant argument specifiers
      local variant_argument_specifiers_text, variant_argument_specifiers_list
      if argument.specifier ~= "n" then  -- specifiers are hidden behind expansion, assume all possibilities with lower confidence
        goto unknown_argument_specifiers
      end
      variant_argument_specifiers_text = extract_text_from_argument(argument)
      if variant_argument_specifiers_text == nil then  -- failed to read specifiers
        goto unknown_argument_specifiers  -- assume all specifiers with lower confidence
      end
      variant_argument_specifiers_list = lpeg.match(parsers.variant_argument_specifiers, variant_argument_specifiers_text)
      if variant_argument_specifiers_list == nil then  -- cound not parse specifiers, assume all possibilities with lower confidence
        goto unknown_argument_specifiers
      end
      variant_argument_specifiers = {}
      for _, argument_specifiers in ipairs(variant_argument_specifiers_list) do
        if #argument_specifiers ~= #base_argument_specifiers then
          if #argument_specifiers < #base_argument_specifiers then  -- variant argument specifiers are shorter than base specifiers
            argument_specifiers = string.format(
              "%s%s",  -- treat the variant specifiers as a prefix with the rest filled in with the base specifiers
              argument_specifiers, base_argument_specifiers:sub(#argument_specifiers + 1)
            )
          else  -- variant argument specifiers are longer than base specifiers
            local context = string.format("%s -> %s", base_argument_specifiers, argument_specifiers)
            issues:add("t403", "function variant of incompatible type", specifiers_byte_range, context)
            return nil  -- give up
          end
        end
        assert(#argument_specifiers == #base_argument_specifiers)
        for i = 1, #argument_specifiers do
          local base_argument_specifier = base_argument_specifiers:sub(i, i)
          local argument_specifier = argument_specifiers:sub(i, i)
          if base_argument_specifier == argument_specifier then  -- variant argument specifier is same as base argument specifier
            goto continue  -- skip further checks
          end
          local any_compatible_specifier = false
          for _, compatible_specifier in ipairs(lpeg.match(parsers.compatible_argument_specifiers, base_argument_specifier)) do
            if argument_specifier == compatible_specifier then  -- variant argument specifier is compatible with base argument specifier
              any_compatible_specifier = true
              break  -- skip further checks
            end
          end
          if not any_compatible_specifier then
            local any_deprecated_specifier = false
            for _, deprecated_specifier in ipairs(lpeg.match(parsers.deprecated_argument_specifiers, base_argument_specifier)) do
              if argument_specifier == deprecated_specifier then  -- variant argument specifier is deprecated regarding the base specifier
                any_deprecated_specifier = true
                break  -- skip further checks
              end
            end
            local context = string.format("%s -> %s", base_argument_specifiers, argument_specifiers)
            if any_deprecated_specifier then
              issues:add("w410", "function variant of deprecated type", specifiers_byte_range, context)
            else
              issues:add("t403", "function variant of incompatible type", specifiers_byte_range, context)
              return nil  -- variant argument specifier is incompatible with base argument specifier, give up
            end
          end
          ::continue::
        end
        table.insert(variant_argument_specifiers, {
          payload = argument_specifiers,
          transcript = argument_specifiers,
          type = TEXT,
          confidence = DEFINITELY
        })
      end
      goto done_parsing

      ::unknown_argument_specifiers::
      -- assume all possible sets of variant argument specifiers with lower confidence
      variant_argument_specifiers = {}
      do
        local compatible_specifier_pattern, compatible_specifier_transcripts = parsers.success, {}
        local any_other_compatible_specifiers = false
        for i = 1, #base_argument_specifiers do
          local base_argument_specifier = base_argument_specifiers:sub(i, i)
          local compatible_specifiers = table.concat(lpeg.match(parsers.compatible_argument_specifiers, base_argument_specifier))
          if #compatible_specifiers == 0 then  -- no compatible specifiers
            return nil  -- give up
          end
          if compatible_specifiers ~= base_argument_specifier then
            any_other_compatible_specifiers = true
          end
          compatible_specifier_pattern = compatible_specifier_pattern * lpeg.S(compatible_specifiers)
          local compatible_specifier_transcript = string.format('[%s]', compatible_specifiers)
          table.insert(compatible_specifier_transcripts, compatible_specifier_transcript)
        end
        if not any_other_compatible_specifiers then  -- no compatible specifiers other than base
          return nil  -- give up
        end
        local compatible_specifiers_transcript = table.concat(compatible_specifier_transcripts)
        table.insert(variant_argument_specifiers, {
          payload = compatible_specifier_pattern,
          transcript = compatible_specifiers_transcript,
          type = PATTERN,
          confidence = MAYBE
        })
      end

      ::done_parsing::
      return variant_argument_specifiers
    end

    -- Using a variable or constant that can store executable tokens may produce a return value.
    local function strengthen_return_value_estimates_from_variable_use(variable_type)
      if lpeg.match(parsers.expl3_data_only_variable_or_constant_type * parsers.eof, variable_type) == nil then
        for _, return_value_type in ipairs(return_value_types) do
          segment[return_value_type] = true
        end
      end
    end

    for call_number, call in ipairs(calls) do
      local call_range = new_range(call_number, call_number, INCLUSIVE, #calls)
      local token_range = call.token_range

      if call.type == STANDALONE_VARIABLE then  -- a standalone variable or constant

        local variable_type = call.variable_type
        strengthen_return_value_estimates_from_variable_use(variable_type)
        local used_csname_argument = {
          analyzed = true,
          specifier = "N",
          token_range = token_range,
        }
        local used_csname = extract_csname_from_argument(used_csname_argument)
        assert(used_csname ~= nil)
        local confidence = DEFINITELY
        local statement = {
          type = VARIABLE_USE,
          call_range = call_range,
          confidence = confidence,
          -- The following attributes are specific to the type.
          used_csname = used_csname,
          used_csname_argument = used_csname_argument,
          variable_type = variable_type,
          use_token_range = token_range,
          is_standalone = true,
        }
        table.insert(statements, statement)
        goto continue

      elseif call.type == CALL then  -- a function call

        -- Ignore error S204 (Missing stylistic whitespaces) in Lua code.
        for _, arguments_number in ipairs(lpeg.match(parsers.expl3_function_call_with_lua_code_argument_csname, call.csname)) do
          local lua_code_argument = call.arguments[arguments_number]
          if #lua_code_argument.token_range > 0 then
            local lua_code_byte_range = token_range_to_byte_range(lua_code_argument.token_range)
            issues:ignore({identifier_prefix = 's204', range = lua_code_byte_range, seen = true})
          end
        end

        -- Report using a comparison conditional without the signature `:nnTF`.
        if call.csname == 'tl_sort:nN' and #call.arguments == 2 then
          -- determine the name of the comparison conditional
          local csname_argument = call.arguments[2]
          assert(csname_argument ~= nil)
          local csname = extract_csname_from_argument(csname_argument)
          if csname ~= nil then
            local _, argument_specifiers = parse_expl3_csname(csname)
            if argument_specifiers ~= nil and argument_specifiers.type == TEXT and argument_specifiers.payload ~= 'nnTF' then
              local csname_byte_range = token_range_to_byte_range(csname_argument.token_range)
              issues:add('e427', 'comparison conditional without signature `:nnTF`', csname_byte_range, argument_specifiers.payload)
            end
          end
        end

        local function_variant_definition
        local function_definition
        local function_undefinition

        local variable_declaration
        local variable_definition
        local variable_use

        local message_definition
        local message_use

        local conditional_function_return
        local sort_return

        -- Process a function variant definition.
        function_variant_definition = lpeg.match(parsers.expl3_function_variant_definition_csname, call.csname)
        if function_variant_definition ~= nil then
          local is_conditional = table.unpack(function_variant_definition)
          -- determine the name of the defined function
          local base_csname_argument = call.arguments[1]
          assert(base_csname_argument ~= nil)
          local base_csname = extract_csname_from_argument(base_csname_argument)
          if base_csname == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          base_csname_argument.analyzed = true
          local base_csname_stem, base_argument_specifiers = parse_expl3_csname(base_csname)
          if base_csname_stem == nil then  -- we couldn't parse the csname, give up
            goto other_statement
          end
          -- determine the variant argument specifiers
          local variant_specifiers_argument = call.arguments[2]
          local variant_argument_specifiers = parse_variant_argument_specifiers(base_csname, variant_specifiers_argument)
          if variant_argument_specifiers == nil then  -- we couldn't parse the variant argument specifiers, give up
            goto other_statement
          end
          assert(variant_specifiers_argument ~= nil)
          variant_specifiers_argument.analyzed = true
          -- determine all defined csnames
          local defined_csnames = {}
          for _, argument_specifiers in ipairs(variant_argument_specifiers) do
            if is_conditional then  -- conditional function
              -- determine the conditions
              local conditions_argument = call.arguments[#call.arguments]
              local conditions = parse_conditions(conditions_argument)
              if conditions == nil then  -- we couldn't determine the conditions, give up
                goto other_statement
              end
              assert(conditions_argument ~= nil)
              conditions_argument.analyzed = true
              -- determine the defined csnames
              for _, condition_table in ipairs(conditions) do
                local condition, condition_confidence = table.unpack(condition_table)
                assert(type(condition_confidence) == "number")
                local base_conditional_csname = get_conditional_function_csname(base_csname_stem, base_argument_specifiers, condition)
                local defined_conditional_csname = get_conditional_function_csname(base_csname_stem, argument_specifiers, condition)
                local confidence = math.min(argument_specifiers.confidence, condition_confidence)
                if base_conditional_csname ~= defined_conditional_csname then
                  table.insert(defined_csnames, {base_conditional_csname, defined_conditional_csname, confidence})
                end
              end
            else  -- non-conditional function
              local defined_csname = replace_argument_specifiers(base_csname_stem, argument_specifiers)
              if base_csname ~= defined_csname then
                table.insert(defined_csnames, {base_csname, defined_csname, argument_specifiers.confidence})
              end
            end
          end
          -- record function variant definition statements for all effectively defined csnames
          for _, defined_csname_table in ipairs(defined_csnames) do  -- lua
            local effective_base_csname, defined_csname, confidence = table.unpack(defined_csname_table)
            local _, defined_argument_specifiers = parse_expl3_csname(defined_csname)
            local expandability = new_expandability()
            if (
              defined_argument_specifiers ~= nil and
              lpeg.match(parsers.x_type_argument_specifiers, defined_argument_specifiers.transcript) ~= nil
            ) then
              local expandability_reason = {
                type = CSNAME,
                payload = defined_csname.transcript,
              }
              expandability:weaken_all(false, false, expandability_reason)
            end
            local statement = {
              type = FUNCTION_VARIANT_DEFINITION,
              call_range = call_range,
              confidence = confidence,
              -- The following attributes are specific to the type.
              base_csname_argument = base_csname_argument,
              base_csname = effective_base_csname,
              defined_csname = defined_csname,
              is_private = is_function_private(base_csname),
              is_conditional = is_conditional,
              maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
              maybe_multiply_defined = false,  -- later filled in by `determine_maybe_multiply_defined_functions()`
              expandability = expandability,  -- later weakened by `determine_expandability()`
              call_file_numbers = nil,  -- later filled in by `determine_function_calls_for_definitions()`
            }
            -- Initialize the return-value estimates, later strengthened by `strengthen_return_value_estimates()` and the flow analysis.
            for _, return_value_type in ipairs(return_value_types) do
              statement[return_value_type] = false
            end
            table.insert(statements, statement)
          end
          goto continue
        end

        -- Process a function definition.
        function_definition = lpeg.match(parsers.expl3_function_definition_csname, call.csname)
        if function_definition ~= nil then
          local nested_segment
          local is_direct = table.unpack(function_definition)
          -- Process a direct function definition.
          if is_direct then
            -- determine the properties of the defined function
            local defined_csname_argument = call.arguments[1]
            local _, _, is_creator_function = table.unpack(function_definition)
            local is_conditional, maybe_definition, maybe_redefinition, is_global, is_protected, is_nopar
            local num_parameters
            if is_creator_function == true then  -- direct application of a creator function
              _, is_conditional, _, maybe_definition, is_global, is_protected, is_nopar = table.unpack(function_definition)
              assert(call.csname_origin ~= nil)
              if call.csname_origin == TEX_PRIMITIVE then
                -- TeX primitives like `\def` and `\let` can be either definitions or redefinitions
                maybe_definition, maybe_redefinition = true, true
              else
                assert(call.csname_origin == AS_WRITTEN)
                maybe_redefinition = not maybe_definition
              end
            else  -- indirect application of a creator function
              local num_parameter_argument = call.arguments[3]
              if num_parameter_argument ~= nil and num_parameter_argument.specifier == "n" then
                local num_parameters_text = extract_text_from_argument(num_parameter_argument)
                if num_parameters_text ~= nil then
                  num_parameter_argument.analyzed = true
                  num_parameters = tonumber(num_parameters_text)
                end
              end
              local creator_function_argument = call.arguments[2]
              assert(creator_function_argument ~= nil)
              local creator_function_csname = extract_csname_from_argument(creator_function_argument)
              if (  -- couldn't determine the name of the creator function, give up
                    creator_function_csname == nil
                    or creator_function_csname.type ~= TEXT
                  ) then
                goto other_statement
              end
              creator_function_argument.analyzed = true
              local actual_function_definition = lpeg.match(parsers.expl3_function_definition_csname, creator_function_csname.payload)
              if actual_function_definition == nil then  -- couldn't understand the creator function, give up
                goto other_statement
              end
              _, is_conditional, _, maybe_definition, is_global, is_protected, is_nopar = table.unpack(actual_function_definition)
              maybe_redefinition = not maybe_definition
            end
            -- determine the name of the defined function
            assert(defined_csname_argument ~= nil)
            local defined_csname = extract_csname_from_argument(defined_csname_argument)
            if defined_csname == nil then  -- we couldn't extract the csname, give up
              goto other_statement
            end
            defined_csname_argument.analyzed = true
            local defined_csname_stem, argument_specifiers = parse_expl3_csname(defined_csname)
            -- determine the replacement text
            local replacement_text_argument = call.arguments[#call.arguments]
            assert(replacement_text_argument ~= nil)
            do
              if replacement_text_argument.specifier ~= "n" then  -- replacement text is hidden behind expansion
                goto skip_replacement_text  -- record partial information
              end
              replacement_text_argument.analyzed = true
              -- determine the number of parameters of the defined function
              local function update_num_parameters(updated_num_parameters)
                assert(updated_num_parameters ~= nil)
                if num_parameters == nil or updated_num_parameters > num_parameters then  -- trust the highest guess
                  num_parameters = updated_num_parameters
                end
              end
              if (
                    argument_specifiers ~= nil
                    and argument_specifiers.type == TEXT
                    and lpeg.match(parsers.N_or_n_type_argument_specifiers, argument_specifiers.payload) ~= nil
                  ) then
                update_num_parameters(#argument_specifiers.payload)
              end
              for _, argument in ipairs(call.arguments) do  -- next, try to look for p-type "TeX parameter" argument specifiers
                if argument.specifier == "p" and argument.num_parameters ~= nil then
                  update_num_parameters(argument.num_parameters)
                  argument.analyzed = true
                  break
                end
              end
              if num_parameters == nil then  -- we couldn't determine the number of parameters
                goto skip_replacement_text  -- record partial information
              end
              -- parse the replacement text and record the function definition
              local doubly_transformed_tokens, second_map_back, second_map_forward = transform_replacement_text_tokens(
                content,
                transformed_tokens,
                issues,
                num_parameters,
                transform_token_range(replacement_text_argument.token_range)
              )
              if doubly_transformed_tokens == nil then  -- we couldn't parse the replacement text
                goto skip_replacement_text  -- record partial information
              end
              assert(second_map_back ~= nil)
              assert(second_map_forward ~= nil)
              local function map_back(...) return first_map_back(second_map_back(...)) end
              local function map_forward(...) return second_map_forward(first_map_forward(...)) end
              nested_segment = {
                type = REPLACEMENT_TEXT,
                location = segment.location,
                nesting_depth = segment.nesting_depth + 1,
                transformed_tokens = {
                  tokens = doubly_transformed_tokens,
                  token_range = replacement_text_argument.token_range,
                  outer_token_range = replacement_text_argument.outer_token_range or replacement_text_argument.token_range,
                  map_back = map_back,
                  map_forward = map_forward,
                },
              }
            end
            ::skip_replacement_text::
            -- determine the token range of the definition excluding the replacement text
            local replacement_text_token_range = replacement_text_argument.outer_token_range or replacement_text_argument.token_range
            local definition_token_range = new_range(token_range:start(), replacement_text_token_range:start(), EXCLUSIVE, #tokens)
            -- determine all effectively defined csnames
            local effectively_defined_csnames = {}
            if is_conditional then  -- conditional function
              -- determine the conditions
              local conditions_argument = call.arguments[#call.arguments - 1]
              local conditions = parse_conditions(conditions_argument)
              if conditions == nil then  -- we couldn't determine the conditions, give up
                goto other_statement
              end
              assert(conditions_argument ~= nil)
              conditions_argument.analyzed = true
              -- determine the defined csnames
              for _, condition_table in ipairs(conditions) do
                local condition, confidence = table.unpack(condition_table)
                if defined_csname_stem == nil or argument_specifiers == nil then  -- we couldn't parse the csname, give up
                  goto other_statement
                end
                local effectively_defined_csname = get_conditional_function_csname(defined_csname_stem, argument_specifiers, condition)
                if condition == "p" and is_protected then
                  local definition_byte_range = token_range_to_byte_range(definition_token_range)
                  local formatted_csname = format_csname(effectively_defined_csname.transcript)
                  issues:add("e404", "protected predicate function", definition_byte_range, formatted_csname)
                end
                table.insert(effectively_defined_csnames, {effectively_defined_csname, confidence})
              end
            else  -- non-conditional function
              effectively_defined_csnames = {{defined_csname, DEFINITELY}}
            end
            -- record the replacement text segment only if there's no chance of giving up
            if nested_segment ~= nil then
              replacement_text_argument.segment_number = add_segment(states, file_number, options, part_number, nested_segment)
              assert(results.segments[replacement_text_argument.segment_number].type == REPLACEMENT_TEXT)
            end
            -- record function definition statements for all effectively defined csnames
            for _, effectively_defined_csname_table in ipairs(effectively_defined_csnames) do  -- lua
              local effectively_defined_csname, confidence = table.unpack(effectively_defined_csname_table)
              -- estimate the expandability of the defined function
              local expandability = new_expandability()
              if nested_segment ~= nil then
                local expandability_reason = {
                  type = SEGMENT,
                  payload = nested_segment,
                }
                expandability:weaken_by(nested_segment.expandability, expandability_reason)
              end
              if is_protected then
                local expandability_reason = {
                  type = CSNAME,
                  payload = effectively_defined_csname.transcript,
                }
                expandability:weaken_all(false, false, expandability_reason)
              end
              local _, effectively_defined_argument_specifiers = parse_expl3_csname(effectively_defined_csname)
              if (
                effectively_defined_argument_specifiers ~= nil and
                lpeg.match(parsers.x_type_argument_specifiers, effectively_defined_argument_specifiers.transcript) ~= nil
              ) then
                local expandability_reason = {
                  type = CSNAME,
                  payload = effectively_defined_csname.transcript,
                }
                expandability:weaken_all(false, false, expandability_reason)
              end
              local statement = {
                type = FUNCTION_DEFINITION,
                call_range = call_range,
                confidence = confidence,
                -- The following attributes are specific to the type.
                subtype = FUNCTION_DEFINITION_DIRECT,
                maybe_definition = maybe_definition,
                maybe_redefinition = maybe_redefinition,
                is_private = is_function_private(defined_csname),
                is_global = is_global,
                defined_csname = effectively_defined_csname,
                defined_csname_argument = defined_csname_argument,
                definition_token_range = definition_token_range,
                maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
                maybe_multiply_defined = false,  -- later filled in by `determine_maybe_multiply_defined_functions()`
                expandability = expandability,  -- later weakened by `determine_expandability()`
                call_segments = nil,  -- later filled in by `determine_function_calls_for_definitions()`
                -- The following attributes are specific to the subtype.
                is_conditional = is_conditional,
                is_protected = is_protected,
                is_nopar = is_nopar,
                replacement_text_argument = replacement_text_argument,
              }
              -- Initialize the return-value estimates, later strengthened by `strengthen_return_value_estimates()` and the flow analysis.
              for _, return_value_type in ipairs(return_value_types) do
                statement[return_value_type] = false
              end
              if nested_segment ~= nil then
                if nested_segment.parent_statements == nil then
                  nested_segment.parent_statements = {}
                end
                table.insert(nested_segment.parent_statements, statement)
              end
              table.insert(statements, statement)
            end
          else
            -- Process an indirect function definition.
            local _, is_conditional, maybe_definition, is_global = table.unpack(function_definition)
            local maybe_redefinition
            assert(call.csname_origin ~= nil)
            if call.csname_origin == TEX_PRIMITIVE then
              -- TeX primitives like `\def` and `\let` can be either definitions or redefinitions
              maybe_definition, maybe_redefinition = true, true
            else
              assert(call.csname_origin == AS_WRITTEN)
              maybe_redefinition = not maybe_definition
            end
            -- determine the name of the defined function
            local defined_csname_argument = call.arguments[1]
            assert(defined_csname_argument ~= nil)
            local defined_csname = extract_csname_from_argument(defined_csname_argument)
            if defined_csname == nil then  -- we couldn't extract the csname, give up
              goto other_statement
            end
            defined_csname_argument.analyzed = true
            -- determine the name of the base function
            local base_csname_argument = call.arguments[2]
            assert(base_csname_argument ~= nil)
            local base_csname = extract_csname_from_argument(base_csname_argument)
            if base_csname == nil then  -- we couldn't extract the csname, give up
              goto other_statement
            end
            base_csname_argument.analyzed = true
            -- determine all effectively defined csnames and effective base csnames
            local effective_defined_and_base_csnames = {}
            if is_conditional then  -- conditional function
              -- parse the base and defined csnames
              local defined_csname_stem, defined_argument_specifiers = parse_expl3_csname(defined_csname)
              if defined_csname_stem == nil then  -- we couldn't parse the defined csname, give up
                goto other_statement
              end
              local base_csname_stem, base_argument_specifiers = parse_expl3_csname(base_csname)
              if base_csname_stem == nil then  -- we couldn't parse the base csname, give up
                goto other_statement
              end
              -- determine the conditions
              local conditions_argument = call.arguments[#call.arguments - 1]
              local conditions = parse_conditions(conditions_argument)
              if conditions == nil then  -- we couldn't determine the conditions, give up
                goto other_statement
              end
              assert(conditions_argument ~= nil)
              conditions_argument.analyzed = true
              -- determine the defined and base csnames
              for _, condition_table in ipairs(conditions) do
                local condition, confidence = table.unpack(condition_table)
                local effectively_defined_csname
                  = get_conditional_function_csname(defined_csname_stem, defined_argument_specifiers, condition)
                local effective_base_csname
                  = get_conditional_function_csname(base_csname_stem, base_argument_specifiers, condition)
                table.insert(effective_defined_and_base_csnames, {effectively_defined_csname, effective_base_csname, confidence})
              end
            else  -- non-conditional function
              effective_defined_and_base_csnames = {{defined_csname, base_csname, DEFINITELY}}
            end
            -- record function definition statements for all effectively defined csnames
            for _, effective_defined_and_base_csname_table in ipairs(effective_defined_and_base_csnames) do  -- lua
              local effectively_defined_csname, effective_base_csname, confidence
                = table.unpack(effective_defined_and_base_csname_table)
              local _, effectively_defined_argument_specifiers = parse_expl3_csname(effectively_defined_csname)
              local expandability = new_expandability()
              if (
                effectively_defined_argument_specifiers ~= nil and
                lpeg.match(parsers.x_type_argument_specifiers, effectively_defined_argument_specifiers.transcript) ~= nil
              ) then
                local expandability_reason = {
                  type = CSNAME,
                  payload = effectively_defined_csname.transcript,
                }
                expandability:weaken_all(false, false, expandability_reason)
              end
              local statement = {
                type = FUNCTION_DEFINITION,
                call_range = call_range,
                confidence = confidence,
                -- The following attributes are specific to the type.
                subtype = FUNCTION_DEFINITION_INDIRECT,
                maybe_definition = maybe_definition,
                maybe_redefinition = maybe_redefinition,
                is_private = is_function_private(defined_csname),
                is_global = is_global,
                defined_csname = effectively_defined_csname,
                defined_csname_argument = defined_csname_argument,
                definition_token_range = token_range,
                maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
                maybe_multiply_defined = false,  -- later filled in by `determine_maybe_multiply_defined_functions()`
                expandability = expandability,  -- later weakened by `determine_expandability()`
                call_segments = nil,  -- later filled in by `determine_function_calls_for_definitions()`
                -- The following attributes are specific to the subtype.
                base_csname = effective_base_csname,
                is_conditional = is_conditional,
              }
              -- Initialize the return-value estimates, later strengthened by `strengthen_return_value_estimates()` and the flow analysis.
              for _, return_value_type in ipairs(return_value_types) do
                statement[return_value_type] = false
              end
              table.insert(statements, statement)
            end
          end
          goto continue
        end

        -- Process a function undefinition.
        function_undefinition = lpeg.match(parsers.expl3_function_undefinition_csname, call.csname)
        if function_undefinition ~= nil then
          local undefined_csname_argument = call.arguments[1]
          assert(undefined_csname_argument ~= nil)
          local undefined_csname = extract_csname_from_argument(undefined_csname_argument)
          if undefined_csname == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          if (
                undefined_csname.type == TEXT
                and lpeg.match(parsers.expl3_expansion_csname, undefined_csname.payload) ~= nil  -- there appears to be expansion, give up
              ) then
            goto other_statement
          end
          undefined_csname_argument.analyzed = true
          local confidence = undefined_csname.type == TEXT and DEFINITELY or MAYBE
          local statement = {
            type = FUNCTION_UNDEFINITION,
            call_range = call_range,
            confidence = confidence,
            -- The following attributes are specific to the type.
            undefined_csname = undefined_csname,
            undefined_csname_argument = undefined_csname_argument,
            maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a variable declaration.
        variable_declaration = lpeg.match(parsers.expl3_variable_declaration_csname, call.csname)
        if variable_declaration ~= nil then
          local variable_type = table.unpack(variable_declaration)
          -- determine the name of the declared variable
          local declared_csname_argument = call.arguments[1]
          if declared_csname_argument == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          local declared_csname = extract_csname_from_argument(declared_csname_argument)
          if declared_csname == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          if (
                declared_csname.type == TEXT
                and lpeg.match(parsers.expl3_expansion_csname, declared_csname.payload) ~= nil  -- there appears to be expansion, give up
              ) then
            goto other_statement
          end
          declared_csname_argument.analyzed = true
          local confidence = declared_csname.type == TEXT and DEFINITELY or MAYBE
          local statement = {
            type = VARIABLE_DECLARATION,
            call_range = call_range,
            confidence = confidence,
            -- The following attributes are specific to the type.
            declared_csname = declared_csname,
            declared_csname_argument = declared_csname_argument,
            maybe_multiply_declared = false,  -- later filled in by `determine_maybe_multiply_declared_variables()`
            maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
            variable_type = variable_type,
            use_segments = nil,  -- later filled in by `determine_variable_uses_for_declarations()`
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a variable or constant definition.
        variable_definition = lpeg.match(parsers.expl3_variable_definition_csname, call.csname)
        if variable_definition ~= nil then
          local variable_type, is_constant, is_global, is_direct, base_variable_type = table.unpack(variable_definition)
          -- determine the name of the defined variable
          local defined_csname_argument = call.arguments[1]
          if defined_csname_argument == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          local defined_csname = extract_csname_from_argument(defined_csname_argument)
          if defined_csname == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          if (
                defined_csname.type == TEXT
                and lpeg.match(parsers.expl3_expansion_csname, defined_csname.payload) ~= nil  -- there appears to be expansion, give up
              ) then
            goto other_statement
          end
          defined_csname_argument.analyzed = true
          -- detect mutability mismatches
          local defined_csname_scope = lpeg.match(parsers.expl3_variable_or_constant_csname_scope, defined_csname.transcript)
          if defined_csname_scope ~= nil then
            local defined_csname_byte_range = token_range_to_byte_range(defined_csname_argument.token_range)
            if is_constant and (defined_csname_scope == "g" or defined_csname_scope == "l") then
              issues:add('e417', 'setting a variable as a constant', defined_csname_byte_range, format_csname(defined_csname.transcript))
            end
            if not is_constant and defined_csname_scope == "c" then
              issues:add('e418', 'setting a constant', defined_csname_byte_range, format_csname(defined_csname.transcript))
            end
            if not is_global and defined_csname_scope == "g" then
              issues:add('e420', 'locally setting a global variable', defined_csname_byte_range, format_csname(defined_csname.transcript))
            end
            if is_global and defined_csname_scope == "l" then
              issues:add('e421', 'globally setting a local variable', defined_csname_byte_range, format_csname(defined_csname.transcript))
            end
          end
          local confidence = defined_csname.type == TEXT and DEFINITELY or MAYBE
          if is_direct then
            -- determine the definition text
            local definition_text_argument = call.arguments[2]
            if definition_text_argument == nil then  -- we couldn't extract the definition text, give up
              goto other_statement
            end
            -- determine whether the definition text is well-understood
            local statement_subtype, _ = classify_tokens(tokens, definition_text_argument.token_range)
            if statement_subtype == OTHER_TOKENS_SIMPLE then
              definition_text_argument.analyzed = true
            end
            -- determine the token range of the definition excluding the definition text
            local definition_text_token_range = definition_text_argument.outer_token_range or definition_text_argument.token_range
            local definition_token_range = new_range(token_range:start(), definition_text_token_range:start(), EXCLUSIVE, #tokens)
            -- For constants, also consider the definition a declaration.
            if is_constant then
              local statement = {
                type = VARIABLE_DECLARATION,
                call_range = call_range,
                confidence = confidence,
                -- The following attributes are specific to the type.
                declared_csname = defined_csname,
                declared_csname_argument = defined_csname_argument,
                maybe_multiply_declared = false,  -- later filled in by `determine_maybe_multiply_declared_variables()`
                maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
                variable_type = variable_type,
                use_segments = nil,  -- later filled in by `determine_variable_uses_for_declarations()`
              }
              table.insert(statements, statement)
            end
            local statement = {
              type = VARIABLE_DEFINITION,
              call_range = call_range,
              confidence = confidence,
              -- The following attributes are specific to the type.
              subtype = VARIABLE_DEFINITION_DIRECT,
              variable_type = variable_type,
              is_constant = is_constant,
              is_global = is_global,
              defined_csname = defined_csname,
              defined_csname_argument = defined_csname_argument,
              definition_token_range = definition_token_range,
              maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
              -- The following attributes are specific to the subtype.
              definition_text_argument = definition_text_argument,
            }
            table.insert(statements, statement)
            -- For boolean variables, extract the definition text into a new segment and analyze its calls.
            if variable_type == "bool" and definition_text_argument.specifier == "n" then
              assert(definition_text_argument.segment_number ~= nil)
              assert(results.segments[definition_text_argument.segment_number].type == BOOLEAN_EXPRESSION)
            end
          else
            -- determine the name of the base variable or constant
            local base_csname_argument = call.arguments[2]
            assert(base_csname_argument ~= nil)
            local base_csname = extract_csname_from_argument(base_csname_argument)
            if base_csname == nil then  -- we couldn't extract the csname, give up
              goto other_statement
            end
            base_csname_argument.analyzed = true
            local statement = {
              type = VARIABLE_DEFINITION,
              call_range = call_range,
              confidence = confidence,
              -- The following attributes are specific to the type.
              subtype = VARIABLE_DEFINITION_INDIRECT,
              variable_type = variable_type,
              is_constant = is_constant,
              is_global = is_global,
              defined_csname = defined_csname,
              defined_csname_argument = defined_csname_argument,
              definition_token_range = token_range,
              maybe_used = false,  -- later filled in by `determine_maybe_used_functions_and_variables()`
              -- The following attributes are specific to the subtype.
              base_csname = base_csname,
              base_csname_argument = base_csname_argument,
              base_variable_type = base_variable_type,
            }
            table.insert(statements, statement)
          end
          goto continue
        end

        -- Process a variable use.
        variable_use = lpeg.match(parsers.expl3_variable_use_csname, call.csname)
        if variable_use ~= nil then
          local variable_type, operation = table.unpack(variable_use)
          -- determine the name of the used variable
          local used_csname_argument = call.arguments[1]
          if used_csname_argument == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          local used_csname = extract_csname_from_argument(used_csname_argument)
          if used_csname == nil then  -- we couldn't extract the csname, give up
            goto other_statement
          end
          if (
                used_csname.type == TEXT
                and lpeg.match(parsers.expl3_expansion_csname, used_csname.payload) ~= nil  -- there appears to be expansion, give up
              ) then
            goto other_statement
          end
          used_csname_argument.analyzed = true
          -- Unlike showing, logging, or counting, using a token list may execute its contents.
          if operation == "use" then
            strengthen_return_value_estimates_from_variable_use(variable_type)
          end
          -- determine the token range of the use excluding any arguments following the used variable name
          local used_csname_token_range = used_csname_argument.outer_token_range or used_csname_argument.token_range
          local use_token_range = new_range(token_range:start(), used_csname_token_range:stop(), INCLUSIVE, #tokens)

          local confidence = used_csname.type == TEXT and DEFINITELY or MAYBE
          local statement = {
            type = VARIABLE_USE,
            call_range = call_range,
            confidence = confidence,
            -- The following attributes are specific to the type.
            used_csname = used_csname,
            used_csname_argument = used_csname_argument,
            variable_type = variable_type,
            use_token_range = use_token_range,
            is_standalone = false,
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a message definition.
        message_definition = lpeg.match(parsers.expl3_message_definition, call.csname)
        if message_definition ~= nil then
          if #call.arguments < 3 or #call.arguments > 4 then  -- we couldn't find the expected number of arguments, give up
            goto other_statement
          end
          local module_argument, message_argument, text_argument, more_text_argument = table.unpack(call.arguments)
          -- determine the number of parameters in the message text

          local function count_parameters_in_message_text(argument)
            local max_parameter_number = 0
            for _, parameter in ipairs(extract_parameter_tokens(argument.token_range)) do
              if parameter.number > 4 then  -- too many parameters, register an error
                local parameter_byte_range = token_range_to_byte_range(parameter.token_range)
                issues:add('e425', 'incorrect parameter in message text', parameter_byte_range, string.format('#%d', parameter.number))
              end
              max_parameter_number = math.max(max_parameter_number, parameter.number)
            end
            return max_parameter_number
          end

          local num_text_parameters = count_parameters_in_message_text(text_argument)
          if more_text_argument ~= nil then
            num_text_parameters = math.max(num_text_parameters, count_parameters_in_message_text(more_text_argument))
          end
          -- parse the module and message names
          local module_name = extract_name_from_tokens(module_argument.token_range)
          if module_name == nil then  -- we couldn't parse the module name, give up
            goto other_statement
          end
          assert(module_argument ~= nil)
          module_argument.analyzed = true
          local message_name = extract_name_from_tokens(message_argument.token_range)
          if message_name == nil then  -- we couldn't parse the message name, give up
            goto other_statement
          end
          assert(message_argument ~= nil)
          message_argument.analyzed = true
          -- determine whether the message text is well-understood
          local statement_subtype, _ = classify_tokens(tokens, text_argument.token_range)
          if statement_subtype == OTHER_TOKENS_SIMPLE then
            text_argument.analyzed = true
          end
          -- determine the token range of the definition excluding the message text
          local text_token_range = text_argument.outer_token_range or text_argument.token_range
          local definition_token_range = new_range(token_range:start(), text_token_range:start(), EXCLUSIVE, #tokens)

          local confidence = module_name.type == TEXT and message_name.type == TEXT and DEFINITELY or MAYBE
          local statement = {
            type = MESSAGE_DEFINITION,
            call_range = call_range,
            confidence = confidence,
            -- The following attributes are specific to the type.
            module_name = module_name,
            module_argument = module_argument,
            message_name = message_name,
            message_argument = message_argument,
            text_argument = text_argument,
            more_text_argument = more_text_argument,
            num_text_parameters = num_text_parameters,
            definition_token_range = definition_token_range,
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a message use.
        message_use = lpeg.match(parsers.expl3_message_use, call.csname)
        if message_use ~= nil then
          if #call.arguments < 2 or #call.arguments > 6 then  -- we couldn't find the expected number of arguments, give up
            goto other_statement
          end
          -- parse the module and message names
          local module_argument, message_argument = table.unpack(call.arguments)
          local module_name = extract_name_from_tokens(module_argument.token_range)
          if module_name == nil then  -- we couldn't parse the module name, give up
            goto other_statement
          end
          assert(module_argument ~= nil)
          module_argument.analyzed = true
          local message_name = extract_name_from_tokens(message_argument.token_range)
          if message_name == nil then  -- we couldn't parse the message name, give up
            goto other_statement
          end
          assert(message_argument ~= nil)
          message_argument.analyzed = true
          -- collect the text arguments
          local text_arguments = {}
          for i = 3, #call.arguments do
            local text_argument = call.arguments[i]
            table.insert(text_arguments, text_argument)
          end
          -- determine the token range of the use excluding any text arguments
          local use_token_range
          if #text_arguments > 0 then
            local first_text_argument_token_range = text_arguments[1].outer_token_range or text_arguments[1].token_range
            use_token_range = new_range(token_range:start(), first_text_argument_token_range:start(), EXCLUSIVE, #tokens)
          else
            use_token_range = token_range
          end

          local confidence = module_name.type == TEXT and message_name.type == TEXT and DEFINITELY or MAYBE
          local statement = {
            type = MESSAGE_USE,
            call_range = call_range,
            confidence = confidence,
            -- The following attributes are specific to the type.
            module_name = module_name,
            module_argument = module_argument,
            message_name = message_name,
            message_argument = message_argument,
            text_arguments = text_arguments,
            use_token_range = use_token_range,
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a conditional function return.
        conditional_function_return = lpeg.match(parsers.expl3_conditional_function_return_csname, call.csname)
        if conditional_function_return ~= nil then
          -- determine the subtype
          local subtype
          if conditional_function_return == true then
            subtype = CONDITIONAL_FUNCTION_RETURN_TRUE
            segment.maybe_returns_true = true
          elseif conditional_function_return == false then
            subtype = CONDITIONAL_FUNCTION_RETURN_FALSE
            segment.maybe_returns_false = true
          else
            error(string.format('Unexpected conditional function return subtype "%s"', conditional_function_return))
          end
          assert(subtype ~= nil)

          local statement = {
            type = CONDITIONAL_FUNCTION_RETURN,
            call_range = call_range,
            confidence = DEFINITELY,
            -- The following attributes are specific to the type.
            subtype = subtype,
          }
          table.insert(statements, statement)
          goto continue
        end

        -- Process a sort return.
        sort_return = lpeg.match(parsers.expl3_sort_return_csname, call.csname)
        if sort_return ~= nil then
          -- determine the subtype
          local subtype
          if sort_return == "same" then
            subtype = SORT_RETURN_SAME
            segment.maybe_returns_same = true
          elseif sort_return == "swapped" then
            subtype = SORT_RETURN_SWAPPED
            segment.maybe_returns_swapped = true
          else
            error(string.format('Unexpected sort return subtype "%s"', sort_return))
          end
          assert(subtype ~= nil)

          local statement = {
            type = SORT_RETURN,
            call_range = call_range,
            confidence = DEFINITELY,
            -- The following attributes are specific to the type.
            subtype = subtype,
          }
          table.insert(statements, statement)
          goto continue
        end

        ::other_statement::
        local statement = {
          type = OTHER_STATEMENT,
          call_range = call_range,
          confidence = NONE,
        }
        table.insert(statements, statement)
      elseif call.type == OTHER_TOKENS then  -- other tokens
        local statement_subtype, confidence = classify_tokens(tokens, call.token_range)
        if statement_subtype == OTHER_TOKENS_COMPLEX then
          for _, return_value_type in ipairs(return_value_types) do
            segment[return_value_type] = true
          end
        end
        local statement = {
          type = OTHER_TOKENS,
          subtype = statement_subtype,
          call_range = call_range,
          confidence = confidence,
        }
        table.insert(statements, statement)
      else
        error('Unexpected call type "' .. call.type .. '"')
      end
      ::continue::
    end
    return statements
  end

  -- Extract statements from function calls.
  local segment_number = 1
  while segment_number <= #results.segments do
    local segment = results.segments[segment_number]
    segment.statements = get_statements(segment)  -- may produce new segments in `results.segments`

    -- In segments that contain T- or F-type branches, associate the statements with these branches.
    if segment.has_nested_tf_branch_segments then
      for _, statement in ipairs(segment.statements) do
        for _, call in statement.call_range:enumerate(segment.calls) do
          for _, argument in ipairs(call.arguments or {}) do
            if argument.segment_number ~= nil then
              local nested_segment = results.segments[argument.segment_number]
              if nested_segment.type == TF_TYPE_ARGUMENTS then
                assert(nested_segment.parent_segment == segment)
                if nested_segment.parent_statements == nil then
                  nested_segment.parent_statements = {}
                end
                table.insert(nested_segment.parent_statements, statement)
                if statement.tf_branch_segments == nil then
                  statement.tf_branch_segments = {}
                end
                table.insert(statement.tf_branch_segments, nested_segment)
              end
            end
          end
        end
      end
    end

    segment_number = segment_number + 1
  end
end

-- Determine the declared, defined, and used constants, variables, functions, and other objects by analyzing the statements
-- from all files in the file group.
local function analyze_group_wide_statements(states, _, options)
  -- Analyze statements once between all files in the file group, not just individual files.
  if states.results.statement_analysis ~= nil then
    return
  end

  -- For each statement category, a predicate selecting member statements, an optional name extractor for the name-keyed
  -- index, and flags controlling whether the category maintains a per-file list and/or a group-wide name-keyed index.
  local statement_category_specifications = {
    FUNCTION_AND_VARIANT_DEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_DEFINITION
          or statement.type == FUNCTION_VARIANT_DEFINITION
      end,
      get_name = function(statement)
        return statement.defined_csname
      end,
      has_statement_list = true,
      has_index = true,
    },
    NON_REDEFINING_DEFINITION_OR_UNDEFINITION = {
      match = function(statement)
        return not statement.maybe_redefined and (
          statement.type == FUNCTION_DEFINITION
          or statement.type == FUNCTION_VARIANT_DEFINITION
          or statement.type == FUNCTION_UNDEFINITION
        )
      end,
      get_name = function(statement)
        if statement.type == FUNCTION_UNDEFINITION then
          return statement.undefined_csname
        else
          return statement.defined_csname
        end
      end,
      has_statement_list = true,
      has_index = true,
    },
    DIRECT_FUNCTION_DEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_DEFINITION
          and statement.subtype == FUNCTION_DEFINITION_DIRECT
      end,
      has_statement_list = true,
    },
    DIRECT_CONDITIONAL_FUNCTION_DEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_DEFINITION
          and statement.subtype == FUNCTION_DEFINITION_DIRECT
          and statement.is_conditional
      end,
      has_segment_list = true,
      has_statement_list = true,
    },
    UNPROTECTED_DIRECT_FUNCTION_DEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_DEFINITION
          and statement.subtype == FUNCTION_DEFINITION_DIRECT
          and not statement.is_protected
      end,
      has_statement_list = true,
    },
    FUNCTION_VARIANT_OR_INDIRECT_DEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_VARIANT_DEFINITION
          or statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
      end,
      has_statement_list = true,
    },
    CALL_OR_INDIRECT_DEFINITION_OR_VARIABLE_USE = {
      match = function(statement)
        return statement.type == FUNCTION_VARIANT_DEFINITION
          or statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
          or statement.type == VARIABLE_USE
          or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_INDIRECT
      end,
      has_statement_list = true,
    },
    VARIABLE_DECLARATION = {
      match = function(statement)
        return statement.type == VARIABLE_DECLARATION
      end,
      get_name = function(statement)
        return statement.declared_csname
      end,
      has_statement_list = true,
      has_index = true,
    },
    DECLARATION_DEFINITION_AND_UNDEFINITION = {
      match = function(statement)
        return statement.type == FUNCTION_DEFINITION
          or statement.type == FUNCTION_VARIANT_DEFINITION
          or statement.type == FUNCTION_UNDEFINITION
          or statement.type == VARIABLE_DECLARATION
          or statement.type == VARIABLE_DEFINITION
      end,
      get_name = function(statement)
        if statement.type == FUNCTION_UNDEFINITION then
          return statement.undefined_csname
        elseif statement.type == VARIABLE_DECLARATION then
          return statement.declared_csname
        else
          return statement.defined_csname
        end
      end,
      has_index = true,
    },
  }

  -- Initialize empty segment lists for each statement category that maintains a list.
  local function new_statement_category_segment_lists()
    local segment_lists = {}
    for category, specification in pairs(statement_category_specifications) do
      if specification.has_segment_list then
        segment_lists[category] = {}
      end
    end
    return segment_lists
  end

  -- Initialize empty statement lists for each statement category that maintains a list.
  local function new_statement_category_statement_lists()
    local statement_lists = {}
    for category, specification in pairs(statement_category_specifications) do
      if specification.has_statement_list then
        statement_lists[category] = {}
      end
    end
    return statement_lists
  end

  -- Initialize empty text name indices for each statement category that maintains an index.
  local function new_statement_category_text_name_indexes()
    local text_name_indexes = {}
    for category, specification in pairs(statement_category_specifications) do
      if specification.has_index then
        text_name_indexes[category] = {}
      end
    end
    return text_name_indexes
  end

  -- For each category that matches the statement, append it to the per-file list (if the category has one) and
  -- to the group-wide name-keyed index (if the category has one).
  local function record_statement(statement_lists, segment_lists, text_name_indexes, segment, statement)
    for category, specification in pairs(statement_category_specifications) do
      if specification.match(statement) then
        if specification.has_segment_list then
          table.insert(segment_lists[category], segment)
        end
        if specification.has_statement_list then
          table.insert(statement_lists[category], statement)
        end
        if specification.has_statement_list and specification.has_segment_list then
          assert(#segment_lists[category] == #statement_lists[category])
        end
        if specification.has_index then
          local index = text_name_indexes[category]
          assert(specification.get_name ~= nil)
          local name = specification.get_name(statement)
          -- Only index names with a direct text representation.
          if name.type ~= TEXT then
            goto next_category
          end
          if index[name.payload] == nil then
            index[name.payload] = {}
          end
          table.insert(index[name.payload], statement)
        end
        ::next_category::
      end
    end
  end

  -- A "maybe-tracker" records the occurrence of names as either a definite text or a probabilistic PEG pattern.
  local function new_maybe_name_tracker()
    return {
      texts = {},
      pattern = parsers.fail,
    }
  end

  -- Record an occurrence of a name in a maybe-tracker.
  local function record_maybe_name(tracker, name)
    if name.type == TEXT then
      tracker.texts[name.payload] = true
    elseif name.type == PATTERN then
      tracker.pattern = tracker.pattern + #(name.payload * parsers.eof) * lpeg.Cc(true)
    else
      error('Unexpected name type "' .. name.type .. '"')
    end
  end

  -- Record an occurrence of a text name in a maybe-tracker.
  local function record_maybe_text_name(tracker, text_name)
    record_maybe_name(tracker, {type = TEXT, payload = text_name, transcript = text_name})
  end

  states.results.statement_analysis = {
    -- Per-category csname-keyed group-wide indices.
    text_name_indexes = new_statement_category_text_name_indexes(),

    -- Maybe-trackers for control sequence, variable, and message names that might be defined, declared, or used.
    maybe = {
      used_csname = new_maybe_name_tracker(),
      defined_csname = new_maybe_name_tracker(),
      declared_variable_csname = new_maybe_name_tracker(),
      used_variable_csname = new_maybe_name_tracker(),
      defined_message_name = new_maybe_name_tracker(),
      used_message_name = new_maybe_name_tracker(),
      defined_private_function_variant = new_maybe_name_tracker(),
    },

    -- Set of csnames definitely defined somewhere in the file group, with a side-index of the file numbers.
    defined_csname_texts = {},
    defined_csname_texts_file_numbers = {},

    -- Set of csnames maybe defined somewhere in the file group; populated only from argument scanning (looser than
    -- `maybe.defined_csname`).
    maybe_defined_csname_texts = {},

    -- Index of segments that potentially call each given function csname, plus a parallel list for ordered iteration.
    called_functions_segments_index = {},
    called_functions_segments_list = {},

    -- Index of segments that potentially use each given variable csname, plus a parallel list for ordered iteration.
    used_variables_segments_index = {},
    used_variables_segments_list = {},

    -- Per-message-name min/max number of text parameters across all definitions.
    defined_message_nums_text_parameters = {},
  }

  -- Collect all segments of top-level and nested tokens, calls, and statements from all files within the group.
  for file_number, state in ipairs(states) do
    local results = state.results
    results.statement_analysis = {
      -- Per-category per-file lists.
      statement_lists = new_statement_category_statement_lists(),
      segment_lists = new_statement_category_segment_lists(),

      -- Auxiliary statement-keyed side-index for unprotected direct function definitions.
      unprotected_direct_function_definition_byte_range_index = {},

      -- File-local event lists with payload-specific tuples.
      defined_csname_texts = {},

      defined_private_function_texts = {},

      defined_private_function_variant_texts = {},
      defined_private_function_variant_byte_ranges = {},
      defined_private_function_variant_csnames = {},

      called_functions_and_variants = {},

      declared_defined_and_used_variable_csname_texts = {},

      declared_variable_csname_texts = {},
      declared_variable_csname_transcripts = {},

      defined_variable_csname_texts = {},
      defined_variable_csname_transcripts = {},
      defined_variable_base_csname_transcripts = {},

      indirect_definition_base_csname_texts = {},

      variant_base_csname_texts = {},

      used_variable_csname_texts = {},
      used_variable_csname_transcripts = {},

      defined_message_name_texts = {},

      used_message_name_texts = {},
      used_message_nums_text_arguments = {},
    }
    local maybe = states.results.statement_analysis.maybe
    for _, segment in ipairs(results.segments or {}) do
      assert(file_number == segment.location.file_number)

      local pathname = state.pathname
      local content = state.content

      local part_number = segment.location.part_number

      local groupings = results.groupings[part_number]
      local tokens = results.tokens[part_number]

      local transformed_tokens = segment.transformed_tokens.tokens
      local map_forward = segment.transformed_tokens.map_forward
      local map_back = segment.transformed_tokens.map_back

      local call_range_to_token_range = get_call_range_to_token_range(segment.calls, #tokens)
      local token_range_to_byte_range = get_token_range_to_byte_range(tokens, #content)

      -- Merge a module name and a message name into a combined fully qualified name.
      local function combine_module_and_message_names(module_name, message_name)
        local transcript = string.format("%s/%s", module_name.transcript, message_name.transcript)
        if module_name.type == TEXT and message_name.type == TEXT then
          return {
            payload = string.format("%s/%s", module_name.payload, message_name.payload),
            transcript = transcript,
            type = TEXT,
          }
        else
          local message_name_pattern
          if module_name.type == TEXT then
            message_name_pattern = lpeg.P(module_name.payload)
          elseif module_name.type == PATTERN then
            message_name_pattern = module_name.payload
          else
            error('Unexpected message name type "' .. module_name.type .. '"')
          end
          message_name_pattern = message_name_pattern * lpeg.P("/")
          if message_name.type == TEXT then
            message_name_pattern = message_name_pattern * lpeg.P(message_name.payload)
          elseif message_name.type == PATTERN then
            message_name_pattern = message_name_pattern * message_name.payload
          else
            error('Unexpected message name type "' .. message_name.type .. '"')
          end
          return {
            payload = message_name_pattern,
            transcript = transcript,
            type = PATTERN,
          }
        end
      end

      -- Try and convert tokens from a range into a csname.
      local function extract_name_from_tokens(token_range)
        return _extract_name_from_tokens(options, pathname, token_range, transformed_tokens, map_forward)
      end

      local already_processed_argument_tokens = {}

      -- Process an argument and record control sequence name usage and definitions.
      local function process_argument_tokens(argument)
        if already_processed_argument_tokens[argument] then
          return
        end
        already_processed_argument_tokens[argument] = true

        -- Record control sequence name usage.
        --- Extract text from tokens within c- and v-type arguments.
        if argument.specifier == "c" or argument.specifier == "v" then
          local csname = extract_name_from_tokens(argument.token_range)
          if csname ~= nil then
            record_maybe_name(maybe.used_csname, csname)
            if csname.type == TEXT and argument.specifier == "v" then
              -- Record control sequence name usage in v-type arguments.
              local used_csname_byte_range = token_range_to_byte_range(argument.token_range)
              table.insert(results.statement_analysis.used_variable_csname_texts, {csname.payload, false, used_csname_byte_range})
            end
          end
        end
        --- Scan control sequence tokens within N- and n-type arguments.
        if lpeg.match(parsers.N_or_n_type_argument_specifier, argument.specifier) ~= nil then
          for _, token in argument.token_range:enumerate(transformed_tokens, map_forward) do
            if token.type == CONTROL_SEQUENCE then
              record_maybe_text_name(maybe.used_csname, token.payload)
              if argument.specifier == "V" then
                -- Record control sequence name usage in V-type arguments.
                table.insert(results.statement_analysis.used_variable_csname_texts, {token.payload, false, token.byte_range})
              end
            end
          end
        end
        -- Record control sequence name definitions and message name definitions and uses.
        --- Scan control sequence tokens within N- and n-type arguments.
        if lpeg.match(parsers.N_or_n_type_argument_specifier, argument.specifier) ~= nil then
          for token_number, token in argument.token_range:enumerate(transformed_tokens, map_forward) do
            if token.type == CONTROL_SEQUENCE then  -- control sequence, process it directly
              local next_token_number = token_number + 1
              if next_token_number <= #transformed_tokens then
                local next_token = transformed_tokens[next_token_number]
                -- Record control sequence name definitions.
                if next_token.type == CONTROL_SEQUENCE then
                  -- Record potential function definitions.
                  if lpeg.match(parsers.expl3_function_definition_csname, token.payload) ~= nil then
                    record_maybe_text_name(maybe.defined_csname, next_token.payload)
                    states.results.statement_analysis.maybe_defined_csname_texts[next_token.payload] = true
                  end
                  -- Record potential variable declarations and definitions.
                  if lpeg.match(parsers.expl3_variable_declaration_csname, token.payload) ~= nil then
                    record_maybe_text_name(maybe.declared_variable_csname, next_token.payload)
                    record_maybe_text_name(maybe.defined_csname, next_token.payload)
                    states.results.statement_analysis.maybe_defined_csname_texts[next_token.payload] = true
                  end
                  local variable_definition = lpeg.match(parsers.expl3_variable_definition_csname, token.payload)
                  if variable_definition ~= nil then
                    record_maybe_text_name(maybe.defined_csname, next_token.payload)
                    states.results.statement_analysis.maybe_defined_csname_texts[next_token.payload] = true
                  end
                -- Record message name definitions and uses.
                elseif next_token.type == CHARACTER and next_token.catcode == 1 then  -- begin grouping, try to collect the module name
                  local message_definition = lpeg.match(parsers.expl3_message_definition, token.payload)
                  local message_use = lpeg.match(parsers.expl3_message_use, token.payload)
                  if message_definition ~= nil or message_use ~= nil then
                    local next_grouping = groupings[map_back(next_token_number)]
                    assert(next_grouping ~= nil)
                    assert(map_forward(next_grouping.start) == next_token_number)
                    if next_grouping.stop ~= nil then  -- balanced text
                      local module_name_token_range = new_range(
                        next_grouping.start + 1,
                        next_grouping.stop - 1,
                        INCLUSIVE + MAYBE_EMPTY,
                        #tokens
                      )
                      local next_next_token_number = map_forward(next_grouping.stop) + 1
                      if next_next_token_number <= #transformed_tokens then
                        local next_next_token = transformed_tokens[next_next_token_number]
                        if next_next_token.type == CHARACTER  -- begin grouping, try to collect the message name
                            and next_next_token.catcode == 1 then
                          local next_next_grouping = groupings[map_back(next_next_token_number)]
                          assert(next_next_grouping ~= nil)
                          assert(map_forward(next_next_grouping.start) == next_next_token_number)
                          if next_next_grouping.stop ~= nil then  -- balanced text
                            local message_name_token_range = new_range(
                              next_next_grouping.start + 1,
                              next_next_grouping.stop - 1,
                              INCLUSIVE + MAYBE_EMPTY,
                              #tokens
                            )
                            local module_name = extract_name_from_tokens(module_name_token_range)
                            local message_name = extract_name_from_tokens(message_name_token_range)
                            if module_name ~= nil and message_name ~= nil then
                              local combined_name = combine_module_and_message_names(module_name, message_name)
                              if message_definition ~= nil then
                                record_maybe_name(maybe.defined_message_name, combined_name)
                              end
                              if message_use ~= nil then
                                record_maybe_name(maybe.used_message_name, combined_name)
                              end
                            end
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end

      for _, statement in ipairs(segment.statements or {}) do
        local token_range = call_range_to_token_range(statement.call_range)
        local byte_range = token_range_to_byte_range(token_range)
        -- Process a function variant definition.
        if statement.type == FUNCTION_VARIANT_DEFINITION then
          local base_csname_byte_range = token_range_to_byte_range(statement.base_csname_argument.token_range)
          -- Record base control sequence names of variants as control sequence name usage.
          record_maybe_name(maybe.used_csname, statement.base_csname)
          if statement.base_csname.type == TEXT then
            table.insert(results.statement_analysis.variant_base_csname_texts, {statement.base_csname.payload, base_csname_byte_range})
          end
          -- Record control sequence name definitions.
          record_maybe_name(maybe.defined_csname, statement.defined_csname)
          if statement.defined_csname.type == TEXT then
            table.insert(results.statement_analysis.defined_csname_texts, {statement.defined_csname.payload, base_csname_byte_range})
            if statement.confidence == DEFINITELY then
              local defined_csname = statement.defined_csname.payload
              states.results.statement_analysis.defined_csname_texts[defined_csname] = true
              if states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname] == nil then
                states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname] = {}
              end
              states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname][file_number] = true
            end
            -- Record private function variant definitions.
            if statement.is_private then
              record_maybe_name(maybe.defined_private_function_variant, statement.defined_csname)
              table.insert(results.statement_analysis.defined_private_function_variant_byte_ranges, byte_range)
              table.insert(results.statement_analysis.defined_private_function_variant_csnames, statement.defined_csname)
              local private_function_variant_number = #results.statement_analysis.defined_private_function_variant_byte_ranges
              table.insert(results.statement_analysis.defined_private_function_variant_texts, private_function_variant_number)
            end
          end
        -- Process a function definition.
        elseif statement.type == FUNCTION_DEFINITION then
          -- Record the base control sequences used in indirect function definitions.
          if statement.subtype == FUNCTION_DEFINITION_INDIRECT then
            record_maybe_name(maybe.used_csname, statement.base_csname)
            if statement.base_csname.type == TEXT then
              table.insert(results.statement_analysis.indirect_definition_base_csname_texts, {statement.base_csname.payload, byte_range})
            end
          end
          -- Record control sequence name usage and definitions.
          record_maybe_name(maybe.defined_csname, statement.defined_csname)
          if statement.defined_csname.type == TEXT then
            local defined_csname = statement.defined_csname.payload
            local defined_csname_byte_range = token_range_to_byte_range(statement.defined_csname_argument.token_range)
            table.insert(results.statement_analysis.defined_csname_texts, {defined_csname, defined_csname_byte_range})
            if statement.confidence == DEFINITELY then
              states.results.statement_analysis.defined_csname_texts[defined_csname] = true
              if states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname] == nil then
                states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname] = {}
              end
              states.results.statement_analysis.defined_csname_texts_file_numbers[defined_csname][file_number] = true
            end
            -- Record private function definition.
            if statement.is_private then
              local definition_byte_range = token_range_to_byte_range(statement.definition_token_range)
              table.insert(
                results.statement_analysis.defined_private_function_texts,
                {defined_csname, definition_byte_range}
              )
            end
          end
          -- Record the byte range for unprotected direct function definitions.
          if statement.subtype == FUNCTION_DEFINITION_DIRECT and not statement.is_protected then
            results.statement_analysis.unprotected_direct_function_definition_byte_range_index[statement] = byte_range
          end
          -- Process the replacement text of a direct function definition that doesn't have a corresponding segment.
          if statement.subtype == FUNCTION_DEFINITION_DIRECT and statement.replacement_text_argument.segment_number == nil then
            process_argument_tokens(statement.replacement_text_argument)
          end
          if statement.subtype ~= FUNCTION_DEFINITION_DIRECT and statement.subtype ~= FUNCTION_DEFINITION_INDIRECT then
            error('Unexpected statement type "' .. statement.type .. '" and subtype "' .. statement.subtype .. '"')
          end
        -- Process a function undefinition.
        elseif statement.type == FUNCTION_UNDEFINITION then
          -- All bookkeeping for function undefinitions is handled via the per-category indices in `record_statement()`.
        -- Process a variable declaration.
        elseif statement.type == VARIABLE_DECLARATION then
          -- Record variable names.
          table.insert(
            results.statement_analysis.declared_variable_csname_transcripts,
            {statement.variable_type, statement.declared_csname.transcript, byte_range}
          )
          record_maybe_name(maybe.declared_variable_csname, statement.declared_csname)
          if statement.declared_csname.type == TEXT then
            local csname = statement.declared_csname.payload
            local declared_csname_byte_range = token_range_to_byte_range(statement.declared_csname_argument.token_range)
            table.insert(
              results.statement_analysis.declared_defined_and_used_variable_csname_texts,
              {statement.variable_type, csname, declared_csname_byte_range}
            )
            table.insert(results.statement_analysis.declared_variable_csname_texts, {csname, declared_csname_byte_range})
          end
        -- Process a variable or constant definition.
        elseif statement.type == VARIABLE_DEFINITION then
          -- Record variable names.
          local definition_byte_range = token_range_to_byte_range(statement.definition_token_range)
          table.insert(
            results.statement_analysis.defined_variable_csname_transcripts,
            {statement.variable_type, statement.defined_csname.transcript, definition_byte_range}
          )
          if statement.subtype == VARIABLE_DEFINITION_INDIRECT then
            table.insert(
              results.statement_analysis.defined_variable_base_csname_transcripts,
              {statement.base_variable_type, statement.base_csname.transcript, definition_byte_range}
            )
          end
          if statement.defined_csname.type == TEXT then
            local csname = statement.defined_csname.payload
            local defined_csname_byte_range = token_range_to_byte_range(statement.defined_csname_argument.token_range)
            table.insert(
              results.statement_analysis.declared_defined_and_used_variable_csname_texts,
              {statement.variable_type, csname, defined_csname_byte_range})
            table.insert(
              results.statement_analysis.defined_variable_csname_texts,
              {csname, defined_csname_byte_range}
            )
          end
          if statement.variable_type == "box" or statement.variable_type == "vbox" or statement.variable_type == "hbox" then
            -- Defining box variables can have useful side effects even if the variable isn't used elsewhere.
            -- Therefore, consider defined box variables to be used for the purpose of issue reporting.
            record_maybe_name(maybe.used_variable_csname, statement.defined_csname)
          end
          -- Record control sequence name usage and definitions.
          if statement.subtype == VARIABLE_DEFINITION_DIRECT then
            process_argument_tokens(statement.definition_text_argument)
          elseif statement.subtype == VARIABLE_DEFINITION_INDIRECT then
            record_maybe_name(maybe.used_variable_csname, statement.base_csname)
            if statement.base_csname.type == TEXT then
              local base_csname_byte_range = token_range_to_byte_range(statement.base_csname_argument.token_range)
              table.insert(
                results.statement_analysis.declared_defined_and_used_variable_csname_texts,
                {statement.variable_type, statement.base_csname.payload, base_csname_byte_range}
              )
              table.insert(
                results.statement_analysis.used_variable_csname_texts,
                {statement.base_csname.payload, false, base_csname_byte_range}
              )
            end
          else
            error('Unexpected statement type "' .. statement.type .. '" and subtype "' .. statement.subtype .. '"')
          end
        -- Process a variable or constant use.
        elseif statement.type == VARIABLE_USE then
          -- Record variable names.
          local use_byte_range = token_range_to_byte_range(statement.use_token_range)
          table.insert(
            results.statement_analysis.used_variable_csname_transcripts,
            {statement.variable_type, statement.used_csname.transcript, use_byte_range}
          )
          record_maybe_name(maybe.used_variable_csname, statement.used_csname)
          if statement.used_csname.type == TEXT then
            local used_csname = statement.used_csname.payload
            local used_csname_byte_range = token_range_to_byte_range(statement.used_csname_argument.token_range)
            table.insert(
              results.statement_analysis.declared_defined_and_used_variable_csname_texts,
              {statement.variable_type, used_csname, used_csname_byte_range}
            )
            table.insert(
              results.statement_analysis.used_variable_csname_texts,
              {used_csname, statement.is_standalone, used_csname_byte_range}
            )
            if states.results.statement_analysis.used_variables_segments_index[used_csname] == nil then
              states.results.statement_analysis.used_variables_segments_index[used_csname] = {}
              states.results.statement_analysis.used_variables_segments_list[used_csname] = {}
            end
            if states.results.statement_analysis.used_variables_segments_index[used_csname][segment] == nil then
              states.results.statement_analysis.used_variables_segments_index[used_csname][segment] = true
              table.insert(states.results.statement_analysis.used_variables_segments_list[used_csname], segment)
            end
          end
        -- Process a message definition.
        elseif statement.type == MESSAGE_DEFINITION then
          -- Record message names.
          local message_name = combine_module_and_message_names(statement.module_name, statement.message_name)
          record_maybe_name(maybe.defined_message_name, message_name)
          if message_name.type == TEXT then
            local definition_byte_range = token_range_to_byte_range(statement.definition_token_range)
            table.insert(results.statement_analysis.defined_message_name_texts, {message_name.payload, definition_byte_range})
            -- Record numbers of text parameters.
            local message_nums = states.results.statement_analysis.defined_message_nums_text_parameters
            if message_nums[message_name.payload] == nil then
              message_nums[message_name.payload] = {
                min = statement.num_text_parameters,
                max = statement.num_text_parameters,
              }
            else
              message_nums[message_name.payload].min = math.min(message_nums[message_name.payload].min, statement.num_text_parameters)
              message_nums[message_name.payload].max = math.max(message_nums[message_name.payload].max, statement.num_text_parameters)
            end
          end
          -- Record control sequence name usage and definitions.
          process_argument_tokens(statement.text_argument)
          if statement.more_text_argument ~= nil then
            process_argument_tokens(statement.more_text_argument)
          end
        -- Process a message use.
        elseif statement.type == MESSAGE_USE then
          -- Record message names.
          local message_name = combine_module_and_message_names(statement.module_name, statement.message_name)
          record_maybe_name(maybe.used_message_name, message_name)
          if message_name.type == TEXT then
            local use_byte_range = token_range_to_byte_range(statement.use_token_range)
            table.insert(results.statement_analysis.used_message_name_texts, {message_name.payload, use_byte_range})
            -- Record numbers of text parameters.
            table.insert(
              results.statement_analysis.used_message_nums_text_arguments,
              {message_name.payload, #statement.text_arguments, byte_range}
            )
          end
          -- Record control sequence name usage and definitions.
          for _, argument in ipairs(statement.text_arguments) do
            process_argument_tokens(argument)
          end
        -- Process an unrecognized statement.
        elseif statement.type == OTHER_STATEMENT then
          -- Record control sequence name usage and definitions.
          for _, call in statement.call_range:enumerate(segment.calls) do
            if states.results.statement_analysis.called_functions_segments_index[call.csname] == nil then
              states.results.statement_analysis.called_functions_segments_index[call.csname] = {}
              states.results.statement_analysis.called_functions_segments_list[call.csname] = {}
            end
            if states.results.statement_analysis.called_functions_segments_index[call.csname][segment] == nil then
              states.results.statement_analysis.called_functions_segments_index[call.csname][segment] = true
              table.insert(states.results.statement_analysis.called_functions_segments_list[call.csname], segment)
            end
            record_maybe_text_name(maybe.used_csname, call.csname)
            local csname_byte_range = token_range_to_byte_range(call.csname_token_range)
            table.insert(results.statement_analysis.called_functions_and_variants, {segment, statement, call.csname, csname_byte_range})
            for _, argument in ipairs(call.arguments) do
              process_argument_tokens(argument)
            end
          end
        -- Process a conditional function or sort return.
        elseif statement.type == CONDITIONAL_FUNCTION_RETURN or statement.type == SORT_RETURN then
        -- Process a block of unrecognized tokens.
        elseif statement.type == OTHER_TOKENS then
          -- Record control sequence name usage by scanning all control sequence tokens.
          for _, token in token_range:enumerate(transformed_tokens, map_forward) do
            if token.type == CONTROL_SEQUENCE then
              record_maybe_text_name(maybe.used_csname, token.payload)
            end
          end
        else
          error('Unexpected statement type "' .. statement.type .. '"')
        end
        -- Record the statement into all matching group-wide categories.
        record_statement(
          results.statement_analysis.statement_lists,
          results.statement_analysis.segment_lists,
          states.results.statement_analysis.text_name_indexes,
          segment,
          statement
        )
        -- Record control sequence name usage and definitions in unanalyzed arguments.
        for _, call in statement.call_range:enumerate(segment.calls) do
          for _, argument in ipairs(call.arguments or {}) do
            if not argument.analyzed then
              process_argument_tokens(argument)
            end
          end
        end
      end
    end
    -- Persistently store the analysis results required by the following analyses.
    results.direct_conditional_function_definitions = {
      segments = results.statement_analysis.segment_lists.DIRECT_CONDITIONAL_FUNCTION_DEFINITION,
      statements = results.statement_analysis.statement_lists.DIRECT_CONDITIONAL_FUNCTION_DEFINITION,
    }
  end
end

-- Reclassify user-defined function calls as a separate statement type.
local function detect_user_defined_function_calls(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)
  assert(states.results.statement_analysis.text_name_indexes ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  if states.results.statement_analysis.statement_lists == nil then
    states.results.statement_analysis.statement_lists = {}
  end
  if states.results.statement_analysis.statement_lists.FUNCTION_CALL == nil then
    states.results.statement_analysis.statement_lists.FUNCTION_CALL = {}
  end
  if states.results.statement_analysis.statement_lists.DEFINITE_FUNCTION_CALL == nil then
    states.results.statement_analysis.statement_lists.DEFINITE_FUNCTION_CALL = {}
  end
  if states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL == nil then
    states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL = {}
  end
  for _, called_function_or_variant in ipairs(results.statement_analysis.called_functions_and_variants) do
    local segment, statement, csname, _ = table.unpack(called_function_or_variant)
    assert(statement.type == OTHER_STATEMENT)
    if states.results.statement_analysis.defined_csname_texts[csname]
        or states.results.statement_analysis.maybe_defined_csname_texts[csname] then
      statement.type = FUNCTION_CALL
      -- The following attributes are specific to the type.
      statement.used_csname = {
        payload = csname,
        transcript = csname,
        type = TEXT
      }
      statement.expandability = new_expandability()  -- later weakened by `determine_expandability()`
      -- If there are any definite function definitions, index the function call and its segment.
      local segment_and_statement = {segment, statement}
      table.insert(states.results.statement_analysis.statement_lists.FUNCTION_CALL, segment_and_statement)
      if states.results.statement_analysis.defined_csname_texts[csname] then
        table.insert(states.results.statement_analysis.statement_lists.DEFINITE_FUNCTION_CALL, segment_and_statement)
        if states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL[csname] == nil then
          states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL[csname] = {}
        end
        table.insert(states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL[csname], segment_and_statement)
      end
      if states.results.statement_analysis.maybe_defined_csname_texts[csname] then
        -- If there are low-confidence function definitions for this control sequence, make the statement low-confidence also.
        statement.confidence = MAYBE
      elseif states.results.statement_analysis.defined_csname_texts[csname] then
        statement.confidence = DEFINITELY
        -- Otherwise, if there are only definite function definitions, record also the file numbers of the function definitions.
        assert(states.results.statement_analysis.defined_csname_texts_file_numbers[csname] ~= nil)
        statement.definition_file_numbers = {}
        for definition_file_number, _ in pairs(states.results.statement_analysis.defined_csname_texts_file_numbers[csname]) do
          table.insert(statement.definition_file_numbers, definition_file_number)
        end
        assert(#statement.definition_file_numbers > 0)
        table.sort(statement.definition_file_numbers)
      else
        error("Failed to determine statement confidence")
      end
      -- Mark expansionless call arguments as analyzed.
      for _, call in statement.call_range:enumerate(segment.calls) do
        for _, argument in ipairs(call.arguments) do
          assert(argument ~= nil)
          if lpeg.match(parsers.expansionless_argument_specifier, argument.specifier) ~= nil then
            argument.analyzed = true
          end
        end
      end
      -- Index the function call.
      table.insert(
        results.statement_analysis.statement_lists.CALL_OR_INDIRECT_DEFINITION_OR_VARIABLE_USE,
        statement
      )
    end
  end
end

-- Weaken the expandability estimates of orphaned function variant and indirect function definitions
-- whose base functions belong to the LaTeX3 standard library.
local function weaken_orphaned_latex3_function_definition_expandability(states, file_number, options)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local pathname = state.pathname
  local results = state.results
  assert(results.statement_analysis ~= nil)

  local latex3_function_csname = parsers.latex3_csname("function", options, pathname)

  local function is_latex3_function_expandable(csname)
    return _is_latex3_function_expandable(latex3_function_csname, csname)
  end

  for _, statement in ipairs(results.statement_analysis.statement_lists.FUNCTION_VARIANT_OR_INDIRECT_DEFINITION) do
    assert(statement.defined_csname ~= nil)
    if statement.base_csname.type == TEXT then
      local base_csname = statement.base_csname.payload
      if states.results.statement_analysis.text_name_indexes.FUNCTION_AND_VARIANT_DEFINITION[base_csname] == nil then
        -- For orphaned definitions, use the expandability declared by LaTeX3, if available.
        local is_latex3_function, is_fully_expandable, is_restricted_expandable = is_latex3_function_expandable(base_csname)
        if is_latex3_function then
          local expandability_reason = {
            type = CSNAME,
            payload = statement.base_csname.transcript,
          }
          statement.expandability:weaken_all(is_fully_expandable, is_restricted_expandable, expandability_reason)
        end
      end
    end
  end
end

-- Determine the expandability of function definitions and segments for a specific expansion context type.
local function _determine_expandability_for_type(
  expansion_context_type,
  -- luacheck: push ignore 214
  _get_function_definitions,
  _get_function_definitions_for,
  _get_function_calls,
  _get_function_calls_for,
  _get_tf_branches,
  _get_tf_branches_for,
  -- luacheck: pop
  states
)
  local function get_function_definitions()
    return _get_function_definitions(states)
  end

  local function get_function_definitions_for(statement)
    return _get_function_definitions_for(states, statement)
  end

  local function get_function_calls()
    return _get_function_calls(states)
  end

  local function get_function_calls_for(statement)
    return _get_function_calls_for(states, statement)
  end

  local function get_tf_branches()
    return _get_tf_branches(states)
  end

  local function get_tf_branches_for(statement)
    return _get_tf_branches_for(states, statement)
  end

  local changed_statement_list, changed_statement_index = {}, {}
  local aggregate_expandabilities, parent_definitions = {}, {}
  local changed_tf_branch_support_list, changed_tf_branch_support_index = {}, {}
  local function_definition_supports, tf_branch_supports = {}, {}

  -- Enqueue a function (variant) definition only once until it has been processed.
  local function enqueue_function_definition(statement)
    assert(statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)
    if not changed_statement_index[statement] then
      changed_statement_index[statement] = true
      table.insert(changed_statement_list, {statement})
    end
  end

  -- Enqueue a function call and its enclosing segment only once until it has been processed.
  local function enqueue_function_call(segment, statement)
    assert(statement.type == FUNCTION_CALL)
    if not changed_statement_index[statement] then
      changed_statement_index[statement] = true
      table.insert(changed_statement_list, {statement, segment})
    end
  end

  -- Enqueue a branch-support group only once until it has been processed.
  local function enqueue_tf_branches(support)
    if not changed_tf_branch_support_index[support] then
      changed_tf_branch_support_index[support] = true
      table.insert(changed_tf_branch_support_list, support)
    end
  end

  -- Record a function (variant) definition with its optimistic expandability estimate.
  local function record_function_definition(statement)
    assert(statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)
    if aggregate_expandabilities[statement] == nil then
      local statement_estimate = statement.expandability:get_estimate(expansion_context_type)
      assert(statement_estimate.maybe_fully_expandable ~= nil and statement_estimate.maybe_restricted_expandable ~= nil)
      aggregate_expandabilities[statement] = {
        maybe_fully_expandable = statement_estimate.maybe_fully_expandable,
        maybe_restricted_expandable = statement_estimate.maybe_restricted_expandable,
      }
    end
  end

  -- Record function (variant) definitions from all files in the group.
  for statement in get_function_definitions() do
    record_function_definition(statement)
  end
  -- Furthermore, also initialize their support counts.
  for statement in get_function_definitions() do
    if statement.type == FUNCTION_VARIANT_DEFINITION
        or statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
    then
      local support = {
        maybe_fully_expandable = 0,
        maybe_restricted_expandable = 0
      }
      local has_base_function_definitions = false
      for other_statement in get_function_definitions_for(statement) do
        has_base_function_definitions = true

        local aggregate_expandability = aggregate_expandabilities[other_statement]
        assert(aggregate_expandability ~= nil)
        if aggregate_expandability.maybe_fully_expandable then
          support.maybe_fully_expandable = support.maybe_fully_expandable + 1
        end
        if aggregate_expandability.maybe_restricted_expandable then
          support.maybe_restricted_expandable = support.maybe_restricted_expandable + 1
        end

        -- For each base definition, record its potential parent definitions.
        if parent_definitions[other_statement] == nil then
          parent_definitions[other_statement] = {}
        end
        table.insert(parent_definitions[other_statement], statement)
      end
      if has_base_function_definitions then
        function_definition_supports[statement] = support
      end
    end
  end

  -- Enqueue all function calls from all files in the group.
  for segment, statement in get_function_calls() do
    enqueue_function_call(segment, statement)
    -- Furthermore, also initialize their support counts.
    local support = {
      maybe_fully_expandable = 0,
      maybe_restricted_expandable = 0
    }
    local has_function_definitions = false
    for other_statement in get_function_definitions_for(statement) do
      has_function_definitions = true

      local aggregate_expandability = aggregate_expandabilities[other_statement]
      assert(aggregate_expandability ~= nil)
      if aggregate_expandability.maybe_fully_expandable then
        support.maybe_fully_expandable = support.maybe_fully_expandable + 1
      end
      if aggregate_expandability.maybe_restricted_expandable then
        support.maybe_restricted_expandable = support.maybe_restricted_expandable + 1
      end
    end
    assert(has_function_definitions)
    function_definition_supports[statement] = support
  end

  -- Initialize the support counts for each statement's alternative branches.
  for segment in get_tf_branches() do
    assert(segment.parent_segment ~= nil)
    assert(segment.parent_statements ~= nil)
    for _, statement in ipairs(segment.parent_statements) do
      if tf_branch_supports[statement] == nil then
        local other_segments, has_implicit_branch = get_tf_branches_for(statement)
        local support = {
          statement = statement,
          parent_segment = segment.parent_segment,
          representative = segment,
          branches = {},
          maybe_fully_expandable = has_implicit_branch and 1 or 0,
          maybe_restricted_expandable = has_implicit_branch and 1 or 0,
        }
        tf_branch_supports[statement] = support
        for other_segment in other_segments do
          assert(other_segment.parent_segment == segment.parent_segment)
          assert(support.branches[other_segment] == nil)
          support.branches[other_segment] = true
          local estimate = other_segment.expandability:get_estimate(expansion_context_type)
          if estimate.maybe_fully_expandable then
            support.maybe_fully_expandable = support.maybe_fully_expandable + 1
          end
          if estimate.maybe_restricted_expandable then
            support.maybe_restricted_expandable = support.maybe_restricted_expandable + 1
          end
        end
        enqueue_tf_branches(support)
      end
      assert(tf_branch_supports[statement] ~= nil)
      assert(tf_branch_supports[statement].branches[segment] ~= nil)
    end
  end

  -- Initially prioritize function (variant) definitions over calls.
  for statement in get_function_definitions() do
    enqueue_function_definition(statement)
  end

  -- Find a potential definition witnessing lost expandability.
  local function get_expandability_reason(statement, expandability_field)
    for other_statement in get_function_definitions_for(statement) do
      if not aggregate_expandabilities[other_statement][expandability_field] then
        return {
          type = STATEMENT,
          payload = other_statement,
        }
      end
    end
    error("No unexpandable potential definition found")
  end

  -- Weaken a function (variant) definition's aggregate estimate when no expandable base definition remains.
  local function update_function_definition(statement)
    local support = function_definition_supports[statement]
    local statement_estimate = statement.expandability:get_estimate(expansion_context_type)
    local maybe_fully_expandable = statement_estimate.maybe_fully_expandable
    local maybe_restricted_expandable = statement_estimate.maybe_restricted_expandable
    if support ~= nil then  -- nil for direct and orphaned function definitions
      maybe_fully_expandable = maybe_fully_expandable and support.maybe_fully_expandable > 0
      maybe_restricted_expandable = maybe_restricted_expandable and support.maybe_restricted_expandable > 0
    end

    local aggregate_expandability = aggregate_expandabilities[statement]
    assert(aggregate_expandability ~= nil)
    local lost_full_expandability = aggregate_expandability.maybe_fully_expandable and not maybe_fully_expandable
    local lost_restricted_expandability = aggregate_expandability.maybe_restricted_expandable and not maybe_restricted_expandable
    if not lost_full_expandability and not lost_restricted_expandability then
      return
    end

    if support ~= nil then
      if lost_full_expandability and statement_estimate.maybe_fully_expandable then
        statement_estimate.not_fully_expandable_reason = get_expandability_reason(statement, "maybe_fully_expandable")
      end
      if lost_restricted_expandability and statement_estimate.maybe_restricted_expandable then
        statement_estimate.not_restricted_expandable_reason = get_expandability_reason(statement, "maybe_restricted_expandable")
      end
    end

    if lost_full_expandability then
      aggregate_expandability.maybe_fully_expandable = false
    end
    if lost_restricted_expandability then
      aggregate_expandability.maybe_restricted_expandable = false
    end

    -- Reduce the support counts for dependent statements.
    local function reduce_support(other_statement)
      local other_support = function_definition_supports[other_statement]
      assert(other_support ~= nil)
      if lost_full_expandability then
        other_support.maybe_fully_expandable = other_support.maybe_fully_expandable - 1
      end
      if lost_restricted_expandability then
        other_support.maybe_restricted_expandable = other_support.maybe_restricted_expandable - 1
      end
      assert(other_support.maybe_fully_expandable >= 0 and other_support.maybe_restricted_expandable >= 0)
    end

    -- Notify the definition's potential parent definitions.
    for _, other_statement in ipairs(parent_definitions[statement] or {}) do
      reduce_support(other_statement)
      enqueue_function_definition(other_statement)
    end

    -- Notify calls potentially using this definition.
    for segment, other_statement in get_function_calls_for(statement) do
      reduce_support(other_statement)
      enqueue_function_call(segment, other_statement)
    end
  end

  -- Weaken a segment and notify its parent definitions or branch group.
  local function weaken_segment(segment, maybe_fully_expandable, maybe_restricted_expandable, reason)
    local segment_estimate = segment.expandability:get_estimate(expansion_context_type)
    assert(segment_estimate.maybe_fully_expandable ~= nil and segment_estimate.maybe_restricted_expandable ~= nil)
    local lost_full_expandability = segment_estimate.maybe_fully_expandable and not maybe_fully_expandable
    local lost_restricted_expandability = segment_estimate.maybe_restricted_expandable and not maybe_restricted_expandable
    if not lost_full_expandability and not lost_restricted_expandability then
      return
    end
    segment_estimate:weaken(maybe_fully_expandable, maybe_restricted_expandable, reason)

    if segment.type == REPLACEMENT_TEXT then
      assert(segment.parent_statements ~= nil)
      for _, other_statement in ipairs(segment.parent_statements) do
        assert(other_statement.type == FUNCTION_DEFINITION and other_statement.subtype == FUNCTION_DEFINITION_DIRECT)
        local parent_estimate = other_statement.expandability:get_estimate(expansion_context_type)
        local parent_definition_changed = (
          parent_estimate.maybe_fully_expandable and not segment_estimate.maybe_fully_expandable or
          parent_estimate.maybe_restricted_expandable and not segment_estimate.maybe_restricted_expandable
        )
        if parent_definition_changed then
          parent_estimate:weaken_by(segment_estimate, {type = SEGMENT, payload = segment})
          if aggregate_expandabilities[other_statement] ~= nil then
            enqueue_function_definition(other_statement)
          end
        end
      end
    elseif segment.type == TF_TYPE_ARGUMENTS then
      for _, statement in ipairs(segment.parent_statements or {}) do
        local support = tf_branch_supports[statement]
        if support ~= nil and support.branches[segment] then
          if lost_full_expandability then
            support.maybe_fully_expandable = support.maybe_fully_expandable - 1
          end
          if lost_restricted_expandability then
            support.maybe_restricted_expandable = support.maybe_restricted_expandable - 1
          end
          assert(support.maybe_fully_expandable >= 0 and support.maybe_restricted_expandable >= 0)
          if lost_full_expandability and support.maybe_fully_expandable == 0
              or lost_restricted_expandability and support.maybe_restricted_expandable == 0 then
            enqueue_tf_branches(support)
          end
        end
      end
    end
  end

  -- Weaken a function call and its enclosing segment when no expandable definition remains.
  local function update_function_call(segment, statement)
    local statement_estimate = statement.expandability:get_estimate(expansion_context_type)

    local support = function_definition_supports[statement]
    assert(support ~= nil)
    if statement_estimate.maybe_fully_expandable and support.maybe_fully_expandable == 0 then
      statement_estimate:weaken(false, true, get_expandability_reason(statement, "maybe_fully_expandable"))
    end
    if statement_estimate.maybe_restricted_expandable and support.maybe_restricted_expandable == 0 then
      statement_estimate:weaken(true, false, get_expandability_reason(statement, "maybe_restricted_expandable"))
    end

    local reason = {type = STATEMENT, payload = statement}
    weaken_segment(
      segment,
      statement_estimate.maybe_fully_expandable,
      statement_estimate.maybe_restricted_expandable,
      reason
    )
  end

  -- Weaken a conditional statement and its enclosing segment when no expandable branch remains.
  local function update_tf_branches(support)
    local maybe_fully_expandable = support.maybe_fully_expandable > 0
    local maybe_restricted_expandable = support.maybe_restricted_expandable > 0

    -- With no support for a property, every explicit reachable branch witnesses its loss.
    local reason = {type = SEGMENT, payload = support.representative}
    local statement = support.statement
    if statement.type == FUNCTION_CALL then
      local statement_estimate = statement.expandability:get_estimate(expansion_context_type)
      statement_estimate:weaken(maybe_fully_expandable, maybe_restricted_expandable, reason)
    end
    weaken_segment(support.parent_segment, maybe_fully_expandable, maybe_restricted_expandable, reason)
  end

  -- Process pending statement and branch-support updates until both worklists are empty.
  while #changed_statement_list > 0 or #changed_tf_branch_support_list > 0 do
    if #changed_statement_list > 0 then
      local statement_and_segment = table.remove(changed_statement_list)
      local statement, segment = table.unpack(statement_and_segment)
      changed_statement_index[statement] = nil
      if statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION then
        update_function_definition(statement)
      elseif statement.type == FUNCTION_CALL then
        assert(segment ~= nil)
        update_function_call(segment, statement)
      else
        error('Unexpected statement type "' .. statement.type .. '"')
      end
    else
      assert(#changed_tf_branch_support_list > 0)
      local support = table.remove(changed_tf_branch_support_list)
      changed_tf_branch_support_index[support] = nil
      update_tf_branches(support)
    end
  end
end

-- Determine the expandability of function definitions and segments for a specific expansion context type.
-- Solve separately for each notion of expandability.
local function _determine_expandability(...)
  for _, expansion_context_type in ipairs(expansion_context_types) do
    _determine_expandability_for_type(expansion_context_type, ...)
  end
  _determine_expandability_for_type(nil, ...)
end

-- Produce all function (variant) definitions.
local function get_function_definitions(states)
  local file_number, statement_number = 1, 0
  return function()
    while file_number <= #states do
      local results = states[file_number].results
      local statements = results.function_and_variant_definitions
      assert(statements ~= nil)
      statement_number = statement_number + 1
      if statement_number > #statements then
        file_number, statement_number = file_number + 1, 0
      else
        return statements[statement_number]
      end
    end
  end
end

-- Determine the immediate potential function definitions for a function call or indirect/variant definition using approximate
-- name-based matching.
local function get_name_based_function_definitions_for(states, statement)
  assert(states.results.statement_analysis ~= nil)

  assert(
    statement.type == FUNCTION_CALL or
    statement.type == FUNCTION_VARIANT_DEFINITION or
    statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
  )

  local csname = statement.type == FUNCTION_CALL and statement.used_csname or statement.base_csname
  if csname.type ~= TEXT then
    return empty_iterator
  end

  local other_statements = states.results.statement_analysis.text_name_indexes.FUNCTION_AND_VARIANT_DEFINITION[csname.payload]
  if other_statements == nil then
    return empty_iterator
  end
  assert(#other_statements > 0)

  local statement_number = 1
  return function()
    if statement_number > #other_statements then
      return nil
    else
      local other_statement = other_statements[statement_number]
      statement_number = statement_number + 1
      return other_statement
    end
  end
end

-- Produce all (definite) function calls.
local function get_function_calls(only_definite, states)
  local segments_and_statements = states.results[only_definite and "definite_function_calls" or "function_calls"]
  assert(segments_and_statements ~= nil)
  if #segments_and_statements == 0 then
    return empty_iterator
  end
  assert(#segments_and_statements > 0)

  local statement_number = 1
  return function()
    if statement_number > #segments_and_statements then
      return nil
    else
      local segment, other_statement = table.unpack(segments_and_statements[statement_number])
      assert(other_statement.type == FUNCTION_CALL)
      statement_number = statement_number + 1
      return segment, other_statement
    end
  end
end

-- Determine the potential function calls for a function (variant) definition, using approximate name-based matching.
local function get_name_based_function_calls_for(states, statement)
  assert(states.results.statement_analysis ~= nil)

  assert(statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)
  if statement.defined_csname.type ~= TEXT then
    return empty_iterator
  end

  local csname = statement.defined_csname.payload
  if states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL[csname] == nil then
    return empty_iterator
  end

  local segments_and_statements = states.results.statement_analysis.text_name_indexes.DEFINITE_FUNCTION_CALL[csname]
  assert(#segments_and_statements > 0)

  local statement_number = 1
  return function()
    if statement_number > #segments_and_statements then
      return nil
    else
      local segment, other_statement = table.unpack(segments_and_statements[statement_number])
      assert(other_statement.type == FUNCTION_CALL)
      statement_number = statement_number + 1
      return segment, other_statement
    end
  end
end

-- Produce all T- and F-branch segments with known parent statements.
local function get_all_tf_branches(states)
  local file_number, segment_number = 1, 0
  return function()
    while file_number <= #states do
      local results = states[file_number].results
      local segment_type_index = results.segment_type_index or {}
      local segments = segment_type_index[TF_TYPE_ARGUMENTS] or {}
      segment_number = segment_number + 1
      if segment_number > #segments then
        file_number, segment_number = file_number + 1, 0
      else
        local segment = segments[segment_number]
        if segment.parent_statements ~= nil then
          return segment
        end
      end
    end
  end
end

-- Produce all T- and F-branches of a conditional statement, and indicate whether an implicit expandable alternative
-- must also be considered.
local function get_all_tf_branches_for(_, statement)
  assert(#statement.call_range == 1)
  local segments = statement.tf_branch_segments
  assert(segments ~= nil and #segments > 0)

  -- Determine whether both T- and F-branches are specified or if there is an implicit expandable alternative.
  local has_t_branch, has_f_branch = false, false
  for _, segment in ipairs(segments) do
    if segment.subtype == T_TYPE_ARGUMENTS then
      has_t_branch = true
    elseif segment.subtype == F_TYPE_ARGUMENTS then
      has_f_branch = true
    else
      error('Unexpected segment subtype "' .. segment.subtype .. '"')
    end
  end
  local has_implicit_branch = not has_t_branch or not has_f_branch

  local segment_number = 0
  return function()
    segment_number = segment_number + 1
    return segments[segment_number]
  end, has_implicit_branch
end

-- Determine the expandability of function definitions and segments, using approximate name-based matching to determine
-- the correspondence between function (variant) definitions and function calls.
local function determine_expandability(states, _, _)
  -- Estimate expandability once for all files in the file group, not just individual files.
  if states.results.determined_expandability ~= nil then
    return
  end
  states.results.determined_expandability = true

  -- Persistently store the analysis results required by the expandability analysis.
  assert(states.results.statement_analysis ~= nil)
  states.results.function_calls = states.results.statement_analysis.statement_lists.FUNCTION_CALL
  states.results.definite_function_calls = states.results.statement_analysis.statement_lists.DEFINITE_FUNCTION_CALL
  for _, state in ipairs(states) do
    local results = state.results
    results.function_and_variant_definitions = results.statement_analysis.statement_lists.FUNCTION_AND_VARIANT_DEFINITION
  end

  local function _get_function_calls(...)
    return get_function_calls(true, ...)
  end

  return _determine_expandability(
    get_function_definitions,
    get_name_based_function_definitions_for,
    _get_function_calls,
    get_name_based_function_calls_for,
    get_all_tf_branches,
    get_all_tf_branches_for,
    states
  )
end

-- Format a representative chain of control sequences explaining lost expandability.
local function format_expandability_reason(object, expansion_context_type, expandability_reason_field, initial_csname)
  local formatted_csname_list, seen_expandability_reasons = {}, {}
  local expandability_estimate = object.expandability:get_estimate(expansion_context_type)
  local expandability_reason = expandability_estimate[expandability_reason_field]

  local function append_csname(csname)
    assert(csname ~= nil)
    local formatted_csname = format_csname(csname)
    if formatted_csname_list[#formatted_csname_list] ~= formatted_csname then
      table.insert(formatted_csname_list, formatted_csname)
    end
  end

  if initial_csname ~= nil then
    append_csname(initial_csname)
  end

  while expandability_reason ~= nil and not seen_expandability_reasons[expandability_reason.payload] do
    assert(expandability_estimate ~= nil)
    seen_expandability_reasons[expandability_reason.payload] = true

    if expandability_reason.type == STATEMENT then
      if expandability_reason.payload.type == FUNCTION_CALL then
        append_csname(expandability_reason.payload.used_csname.transcript)
      else
        assert(expandability_reason.payload.type == FUNCTION_DEFINITION or expandability_reason.payload.type == FUNCTION_VARIANT_DEFINITION)
        append_csname(expandability_reason.payload.defined_csname.transcript)
      end
    elseif expandability_reason.type == SEGMENT then
      -- Segments are unnamed.
    elseif expandability_reason.type == CSNAME then
      append_csname(expandability_reason.payload)
    else
      error('Unexpected expandability reason type "' .. expandability_reason.type .. '"')
    end

    if expandability_reason.payload.expandability == nil then
      expandability_estimate, expandability_reason = nil, nil
    else
      expandability_estimate = expandability_reason.payload.expandability:get_estimate(expansion_context_type)
      expandability_reason = expandability_estimate[expandability_reason_field]
    end
  end

  if #formatted_csname_list > 0 then
    return _format_expandability_reason(formatted_csname_list)
  else
    return nil
  end
end

-- Report any issues.
local function report_issues(states, file_number, options)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local pathname = state.pathname
  local content = state.content
  local results = state.results
  assert(results.statement_analysis ~= nil)
  local issues = state.issues
  local maybe = states.results.statement_analysis.maybe

  -- Check whether a text name has been recorded in a maybe-tracker, either as a text or as a pattern match.
  local function matches_maybe_text_name(tracker, text_name)
    if tracker.texts[text_name] then
      return true
    end
    return lpeg.match(tracker.pattern, text_name) ~= nil
  end

  --- Report issues apparent from the collected information.
  local expl3_well_known_csname = parsers.expl3_well_known_csname(options, pathname)
  local expl3_well_known_message_name = parsers.expl3_well_known_message_name(options, pathname)
  local latex3_variable_csname = parsers.latex3_csname("variable", options, pathname)

  ---- Report unused private functions.
  for _, defined_private_function_text in ipairs(results.statement_analysis.defined_private_function_texts) do
    local defined_csname, byte_range = table.unpack(defined_private_function_text)
    if lpeg.match(expl3_well_known_csname, defined_csname) == nil
        and not matches_maybe_text_name(maybe.used_csname, defined_csname) then
      issues:add('w401', 'unused private function', byte_range, format_csname(defined_csname))
    end
  end

  ---- Report unused private function variants.
  local used_private_function_variants = {}
  for private_function_variant_number, _ in ipairs(results.statement_analysis.defined_private_function_variant_byte_ranges) do
    used_private_function_variants[private_function_variant_number] = false
  end
  for _, private_function_variant_number in ipairs(results.statement_analysis.defined_private_function_variant_texts) do
    local csname = results.statement_analysis.defined_private_function_variant_csnames[private_function_variant_number]
    assert(csname.type == TEXT)
    if matches_maybe_text_name(maybe.used_csname, csname.payload) then
      used_private_function_variants[private_function_variant_number] = true
    end
  end
  for maybe_used_csname, _ in pairs(maybe.used_csname.texts) do
    -- NOTE: Although we might want to also test whether `maybe.defined_private_function_variant.pattern` and
    -- `maybe.used_csname.pattern` overlap, intersection is undecideable for parsing expression languages (PELs). In
    -- theory, we could use regular expressions instead of PEG patterns, since intersection is decideable for regular
    -- languages. In practice, there are no Lua libraries that would implement the required algorithms. Therefore, it
    -- seems more practical to just accept that low-confidence function variant definitions and function uses don't
    -- interact, not just because the technical difficulty but also because the combined confidence is just too low.
    local private_function_variant_number = lpeg.match(maybe.defined_private_function_variant.pattern, maybe_used_csname)
    if private_function_variant_number ~= nil then
      local csname = results.statement_analysis.defined_private_function_variant_csnames[private_function_variant_number]
      assert(csname.type == PATTERN)
      used_private_function_variants[private_function_variant_number] = true
    end
  end
  for private_function_variant_number, byte_range in ipairs(results.statement_analysis.defined_private_function_variant_byte_ranges) do
    local csname = results.statement_analysis.defined_private_function_variant_csnames[private_function_variant_number]
    assert(csname.type == TEXT or csname.type == PATTERN)
    if not used_private_function_variants[private_function_variant_number] then
      issues:add('w402', 'unused private function variant', byte_range, format_csname(csname.transcript))
    end
  end

  ---- Report function variants for undefined functions.
  for _, variant_base_csname_text in ipairs(results.statement_analysis.variant_base_csname_texts) do
    local base_csname, byte_range = table.unpack(variant_base_csname_text)
    if lpeg.match(expl3_well_known_csname, base_csname) == nil
        and not matches_maybe_text_name(maybe.defined_csname, base_csname) then
      issues:add('e405', 'function variant for an undefined function', byte_range, format_csname(base_csname))
    end
  end

  ---- Report calls to undefined functions and function variants.
  for _, called_function_or_variant in ipairs(results.statement_analysis.called_functions_and_variants) do
    local _, _, csname, byte_range = table.unpack(called_function_or_variant)
    if lpeg.match(parsers.expl3like_function_csname, csname) ~= nil
        and lpeg.match(expl3_well_known_csname, csname) == nil
        and not matches_maybe_text_name(maybe.defined_csname, csname) then
      issues:add('e408', 'calling an undefined function', byte_range, format_csname(csname))
    end
  end

  ---- Report indirect function definitions from undefined base functions.
  for _, indirect_definition_base_csname_text in ipairs(results.statement_analysis.indirect_definition_base_csname_texts) do
    local csname, byte_range = table.unpack(indirect_definition_base_csname_text)
    if lpeg.match(parsers.expl3like_function_csname, csname) ~= nil
        and lpeg.match(expl3_well_known_csname, csname) == nil
        and not matches_maybe_text_name(maybe.defined_csname, csname) then
      issues:add('e411', 'indirect function definition from an undefined function', byte_range, format_csname(csname))
    end
  end

  ---- Report malformed function names.
  for _, defined_csname_text in ipairs(results.statement_analysis.defined_csname_texts) do
    local defined_csname, byte_range = table.unpack(defined_csname_text)
    if (
          lpeg.match(parsers.expl3like_csname, defined_csname) ~= nil
          and lpeg.match(expl3_well_known_csname, defined_csname) == nil
          and lpeg.match(parsers.expl3_function_csname, defined_csname) == nil
        ) then
      issues:add('s412', 'malformed function name', byte_range, format_csname(defined_csname))
    end
  end

  ---- Report malformed variable and constant names.
  for _, declared_defined_and_used_variable_csname_text
      in ipairs(results.statement_analysis.declared_defined_and_used_variable_csname_texts) do
    local variable_type, variable_csname, byte_range = table.unpack(declared_defined_and_used_variable_csname_text)
    if variable_type == "quark" or variable_type == "scan" then
      if lpeg.match(parsers.expl3_quark_or_scan_mark_csname, variable_csname) == nil then
        issues:add('s414', 'malformed quark or scan mark name', byte_range, format_csname(variable_csname))
      end
    else
      if (
            lpeg.match(parsers.expl3like_csname, variable_csname) ~= nil
            and lpeg.match(parsers.expl3_scratch_variable_csname, variable_csname) == nil
            and lpeg.match(parsers.expl3_variable_or_constant_csname, variable_csname) == nil
            and lpeg.match(latex3_variable_csname, variable_csname) == nil
          ) then
        issues:add('s413', 'malformed variable or constant name', byte_range, format_csname(variable_csname))
      end
    end
  end

  ---- Report unused variables and constants.
  for _, declared_variable_csname_text in ipairs(results.statement_analysis.declared_variable_csname_texts) do
    local variable_csname, byte_range = table.unpack(declared_variable_csname_text)
    if (
          lpeg.match(parsers.expl3like_csname, variable_csname) ~= nil
          and not matches_maybe_text_name(maybe.used_variable_csname, variable_csname)
          and not matches_maybe_text_name(maybe.used_csname, variable_csname)
        ) then
      issues:add('w415', 'unused variable or constant', byte_range, format_csname(variable_csname))
    end
  end

  ---- Report undeclared variables.
  for _, defined_variable_csname_text in ipairs(results.statement_analysis.defined_variable_csname_texts) do
    local variable_csname, byte_range = table.unpack(defined_variable_csname_text)
    if (
          lpeg.match(parsers.expl3like_csname, variable_csname) ~= nil
          and lpeg.match(expl3_well_known_csname, variable_csname) == nil
          and lpeg.match(parsers.expl3_scratch_variable_csname, variable_csname) == nil
          and not matches_maybe_text_name(maybe.declared_variable_csname, variable_csname)
        ) then
      issues:add('w416', 'setting an undeclared variable', byte_range, format_csname(variable_csname))
    end
  end

  ---- Report using undefined variables or constants.
  for _, used_variable_csname_text in ipairs(results.statement_analysis.used_variable_csname_texts) do
    local variable_csname, is_standalone, byte_range = table.unpack(used_variable_csname_text)
    if (
          not is_standalone  -- do not check standalone variable or constant control sequences, which may originate from misunderstood calls
          and lpeg.match(parsers.expl3like_csname, variable_csname) ~= nil
          and lpeg.match(expl3_well_known_csname, variable_csname) == nil
          and lpeg.match(parsers.expl3_scratch_variable_csname, variable_csname) == nil
          and not matches_maybe_text_name(maybe.declared_variable_csname, variable_csname)
        ) then
      issues:add('w419', 'using an undeclared variable or constant', byte_range, format_csname(variable_csname))
    end
  end

  ---- Report using variables and constants of incompatible types.
  for _, declared_variable_csname_transcript in ipairs(results.statement_analysis.declared_variable_csname_transcripts) do
    local declaration_type, csname_transcript, byte_range = table.unpack(declared_variable_csname_transcript)
    local csname_type = lpeg.match(parsers.expl3_variable_or_constant_csname_type, csname_transcript)
    if csname_type ~= nil then
      -- For declarations, we require that the the declaration type <= the variable type.
      -- For example, `\str_new:N \g_example_tl` is OK but `\tl_new:N \g_example_str` is not.
      local subtype, supertype = declaration_type, csname_type
      if not is_subtype(subtype, supertype) then
        local context = string.format("!(%s <= %s)", subtype, supertype)
        issues:add('t422', 'using a variable of an incompatible type', byte_range, context)
      end
    end
  end
  for _, defined_variable_csname_transcript in ipairs(results.statement_analysis.defined_variable_csname_transcripts) do
    local definition_type, csname_transcript, byte_range = table.unpack(defined_variable_csname_transcript)
    local csname_type = lpeg.match(parsers.expl3_variable_or_constant_csname_type, csname_transcript)
    if csname_type ~= nil then
      -- For definitions, we require that the definition type <= the defined variable type.
      -- For example, `\clist_gset:Nn \g_example_tl ...` is OK but `\tl_gset:Nn \g_example_clist ...` is not.
      local subtype, supertype = definition_type, csname_type
      if not is_subtype(subtype, supertype) then
        local context = string.format("!(%s <= %s)", subtype, supertype)
        issues:add('t422', 'using a variable of an incompatible type', byte_range, context)
      end
    end
  end
  for _, defined_variable_base_csname_transcript in ipairs(results.statement_analysis.defined_variable_base_csname_transcripts) do
    local definition_type, csname_transcript, byte_range = table.unpack(defined_variable_base_csname_transcript)
    local csname_type = lpeg.match(parsers.expl3_variable_or_constant_csname_type, csname_transcript)
    if csname_type ~= nil then
      -- Additionally, for indirect definitions, we also require that the base variable type <= the definition type.
      -- For example, `\tl_gset_eq:NN ... \g_example_str` is OK but `\str_gset_eq:NN ... \g_example_tl` is not.
      local subtype, supertype = csname_type, definition_type
      if not is_subtype(subtype, supertype) then
        local context = string.format("!(%s <= %s)", subtype, supertype)
        issues:add('t422', 'using a variable of an incompatible type', byte_range, context)
      end
    end
  end
  for _, used_variable_csname_transcript in ipairs(results.statement_analysis.used_variable_csname_transcripts) do
    local use_type, csname_transcript, byte_range = table.unpack(used_variable_csname_transcript)
    local csname_type = lpeg.match(parsers.expl3_variable_or_constant_csname_type, csname_transcript)
    -- For uses, we require a potential compatibility between the use type and the variable type.
    -- For example, both `\str_count:N \g_example_tl` and `\tl_count:N \g_example_str` are OK.
    if csname_type ~= nil and not is_maybe_compatible_type(use_type, csname_type) then
      local context = string.format("!(%s ~= %s)", use_type, csname_type)
      issues:add('t422', 'using a variable of an incompatible type', byte_range, context)
    end
  end

  -- Report unused messages.
  for _, defined_message_name_text in ipairs(results.statement_analysis.defined_message_name_texts) do
    local message_name_text, byte_range = table.unpack(defined_message_name_text)
    if not matches_maybe_text_name(maybe.used_message_name, message_name_text) then
      issues:add('w423', 'unused message', byte_range, message_name_text)
    end
  end

  -- Report using an undefined message.
  for _, used_message_name_text in ipairs(results.statement_analysis.used_message_name_texts) do
    local message_name_text, byte_range = table.unpack(used_message_name_text)
    if (
          lpeg.match(expl3_well_known_message_name, message_name_text) == nil
          and not matches_maybe_text_name(maybe.defined_message_name, message_name_text)
        ) then
      issues:add('e424', 'using an undefined message', byte_range, message_name_text)
    end
  end

  -- Report supplying incorrect numbers of arguments to a message.
  for _, used_message_num_text_arguments in ipairs(results.statement_analysis.used_message_nums_text_arguments) do
    local message_name_text, num_arguments, byte_range = table.unpack(used_message_num_text_arguments)
    local num_parameters = states.results.statement_analysis.defined_message_nums_text_parameters[message_name_text]
    if num_parameters ~= nil and (num_arguments < num_parameters.min or num_arguments > num_parameters.max) then
      local context
      if num_arguments < num_parameters.min then
        context = string.format('%d < %d', num_arguments, num_parameters.min)
      else
        context = string.format('%d > %d', num_arguments, num_parameters.max)
      end
      issues:add('w426', 'incorrect number of arguments supplied to message', byte_range, context)
    end
  end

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
      issues:add("e428", "unexpandable or restricted-expandable boolean expression", byte_range, context)
    end
  end

  -- Report unexpandable functions defined as unprotected.
  for _, statement in ipairs(results.statement_analysis.statement_lists.UNPROTECTED_DIRECT_FUNCTION_DEFINITION) do
    assert(statement.type == FUNCTION_DEFINITION)
    assert(statement.subtype == FUNCTION_DEFINITION_DIRECT)
    assert(not statement.is_protected)
    local expansion_context_type, statement_estimate = statement.expandability:get_most_optimistic_estimate()
    if not statement_estimate.maybe_restricted_expandable then
      local byte_range = results.statement_analysis.unprotected_direct_function_definition_byte_range_index[statement]
      local initial_csname = statement.defined_csname.transcript
      local context = format_expandability_reason(statement, expansion_context_type, "not_restricted_expandable_reason", initial_csname)
      issues:add("w429", "defined an unexpandable function as unprotected", byte_range, context)
    end
  end
end

-- Determine and record the potential function calls for all function (variant) definitions.
local function determine_function_calls_for_definitions(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  for _, statement in ipairs(results.statement_analysis.statement_lists.FUNCTION_AND_VARIANT_DEFINITION) do
    assert(statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION)
    if statement.defined_csname.type == TEXT then
      local defined_csname = statement.defined_csname.payload
      statement.call_segments = states.results.statement_analysis.called_functions_segments_list[defined_csname]
    end
  end
end

-- Determine and record the potential variable uses for all variable declarations.
local function determine_variable_uses_for_declarations(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  for _, statement in ipairs(results.statement_analysis.statement_lists.VARIABLE_DECLARATION) do
    assert(statement.type == VARIABLE_DECLARATION)
    if statement.declared_csname.type == TEXT then
      local declared_csname = statement.declared_csname.payload
      statement.use_segments = states.results.statement_analysis.used_variables_segments_list[declared_csname]
    end
  end
end

-- Determine which function (variant) (un)definitions and variable/constant declarations/definitions might actually affect any
-- function calls in the current file group. This information is used to exclude definitely unused declaratations/(un)definitions
-- from future analyses to improve performance.
local function determine_maybe_used_functions_and_variables(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  -- For each function/variable use, first collect all relevant (potentially but not necessarily reaching) definitions to a temporary list.
  local declaration_definition_and_undefinition_index
    = states.results.statement_analysis.text_name_indexes.DECLARATION_DEFINITION_AND_UNDEFINITION
  local declaration_definition_and_undefinition_list = {}
  local seen_used_csnames = {}
  for _, statement in ipairs(results.statement_analysis.statement_lists.CALL_OR_INDIRECT_DEFINITION_OR_VARIABLE_USE) do
    local used_csname
    if statement.type == FUNCTION_CALL or statement.type == VARIABLE_USE then
      used_csname = statement.used_csname
    elseif statement.type == FUNCTION_VARIANT_DEFINITION then
      used_csname = statement.base_csname
    elseif statement.type == FUNCTION_DEFINITION then
      assert(statement.subtype == FUNCTION_DEFINITION_INDIRECT)
      used_csname = statement.base_csname
    elseif statement.type == VARIABLE_DEFINITION then
      assert(statement.subtype == VARIABLE_DEFINITION_INDIRECT)
      used_csname = statement.base_csname
    else
      error('Unexpected statement type "' .. statement.type .. '" and subtype "' .. statement.subtype .. '"')
    end
    assert(used_csname ~= nil)
    if used_csname.type ~= TEXT then
      goto next_statement
    end
    -- Do not repeatedly check the same calls.
    if seen_used_csnames[used_csname.payload] ~= nil then
      goto next_statement
    end
    seen_used_csnames[used_csname.payload] = true
    for _, other_statement in ipairs(declaration_definition_and_undefinition_index[used_csname.payload] or {}) do
      -- Do not repeatedly check the same definitions.
      if other_statement.maybe_used then
        goto next_other_statement
      end
      table.insert(declaration_definition_and_undefinition_list, other_statement)
      ::next_other_statement::
    end
    ::next_statement::
  end

  -- Then, resolve all function variant and indirect function definition calls to the originating direct function definitions,
  -- if any, and mark all intermediate function variant and indirect function definitions as well as all final direct function
  -- definitions and undefinitions as potentially used by some function calls.
  local statement_number, seen_statements = 1, {}
  while statement_number <= #declaration_definition_and_undefinition_list do
    local statement = declaration_definition_and_undefinition_list[statement_number]
    -- Detect any loops within the graph.
    if seen_statements[statement] ~= nil then
      goto next_statement
    end
    seen_statements[statement] = true
    -- Mark the statement as potentially used by some function calls.
    statement.maybe_used = true
    if statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_DIRECT
        or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_DIRECT
        or statement.type == FUNCTION_UNDEFINITION
        or statement.type == VARIABLE_DECLARATION then
      -- Take no further action for direct function/variable definitions, function undefinitions, and variable declarations.
      goto next_statement
    elseif statement.type == FUNCTION_DEFINITION and statement.subtype == FUNCTION_DEFINITION_INDIRECT
        or statement.type == VARIABLE_DEFINITION and statement.subtype == VARIABLE_DEFINITION_INDIRECT
        or statement.type == FUNCTION_VARIANT_DEFINITION then
      -- Resolve the indirect function/variant definitions and function variant definitions.
      if statement.base_csname.type ~= TEXT then
        goto next_statement
      end
      for _, other_statement in ipairs(declaration_definition_and_undefinition_index[statement.base_csname.payload] or {}) do
        -- Do not repeatedly check the same definitions.
        if other_statement.maybe_used then
          goto next_other_statement
        end
        table.insert(declaration_definition_and_undefinition_list, other_statement)
        ::next_other_statement::
      end
    else
      error('Unexpected statement type "' .. statement.type .. '" and subtype "' .. statement.subtype .. '"')
    end
    ::next_statement::
    statement_number = statement_number + 1
  end
end

-- Determine which variables might be multiply declared.
local function determine_maybe_multiply_declared_variables(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  -- For each variable declaration, check if other declarations exist.
  local variable_declaration_index = states.results.statement_analysis.text_name_indexes.VARIABLE_DECLARATION
  for _, statement in ipairs(results.statement_analysis.statement_lists.VARIABLE_DECLARATION) do
    assert(statement.type == VARIABLE_DECLARATION)
    if statement.declared_csname.type == TEXT then
      local other_statements = variable_declaration_index[statement.declared_csname.payload]
      assert(other_statements ~= nil)
      if #other_statements > 1 then
        statement.maybe_multiply_declared = true
      end
    end
  end
end

-- Determine which functions might be multiply defined.
local function determine_maybe_multiply_defined_functions(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  -- For each non-redefining function definition, check if other non-redefining definitions exist.
  local non_redefining_index
    = states.results.statement_analysis.text_name_indexes.NON_REDEFINING_DEFINITION_OR_UNDEFINITION
  for _, statement in ipairs(results.statement_analysis.statement_lists.NON_REDEFINING_DEFINITION_OR_UNDEFINITION) do
    local defined_or_undefined_csname
    if statement.type == FUNCTION_DEFINITION or statement.type == FUNCTION_VARIANT_DEFINITION then
      defined_or_undefined_csname = statement.defined_csname
    elseif statement.type == FUNCTION_UNDEFINITION then
      defined_or_undefined_csname = statement.undefined_csname
    else
      error('Unexpected statement type "' .. statement.type .. '"')
    end
    assert(defined_or_undefined_csname ~= nil)
    if defined_or_undefined_csname.type == TEXT then
      local other_statements = non_redefining_index[defined_or_undefined_csname.payload]
      if other_statements ~= nil and #other_statements > 1 then
        statement.maybe_multiply_defined = true
      end
    end
  end
end

-- Determine whether an unrecognized statement or an unresolved function call may return a value independently of its T- or F-branches.
local function may_return_outside_tf_branches(segment, statement)
  assert(statement.type == OTHER_STATEMENT or statement.type == FUNCTION_CALL)
  if statement.tf_branch_segments == nil then
    return true
  end

  -- A non-branch argument may itself contain code that returns a value (e.g. the case code of a `\str_case:nnTF` call).
  -- In this case, conservatively allow all return values even if the T- and F-branches do not return any values.
  local transformed_tokens = segment.transformed_tokens.tokens
  local map_forward = segment.transformed_tokens.map_forward
  for _, call in statement.call_range:enumerate(segment.calls) do
    for _, argument in ipairs(call.arguments or {}) do
      if argument.specifier == "T" or argument.specifier == "F" then
        goto next_argument
      end
      -- Exclude arguments analyzed as separate segments.
      if argument.analyzed and argument.segment_number ~= nil then
        goto next_argument
      end
      -- Ignore simple tokens and variables or constants that do not store executable token lists.
      for _, token in argument.token_range:enumerate(transformed_tokens, map_forward) do
        if not is_token_simple(token) and
            (token.type ~= CONTROL_SEQUENCE or lpeg.match(parsers.expl3_data_only_variable_or_constant_csname, token.payload) == nil) then
          return true
        end
      end
      ::next_argument::
    end
  end
  return false
end

-- Strengthen the return-value estimates for segments and statements.
local function strengthen_return_value_estimates(states, file_number, _)
  assert(states.results.statement_analysis ~= nil)

  local state = states[file_number]

  local results = state.results
  assert(results.statement_analysis ~= nil)

  -- Strengthen the estimates for all direct function definition statements based on their replacement text segments.
  -- We can't do this when we create the statements, because the replacement texts haven't had their statements
  -- recognized at that point.
  for _, statement in ipairs(results.statement_analysis.statement_lists.DIRECT_FUNCTION_DEFINITION) do
    if statement.replacement_text_argument.segment_number == nil then
      for _, return_value_type in ipairs(return_value_types) do
        statement[return_value_type] = true
      end
    else
      local nested_segment = results.segments[statement.replacement_text_argument.segment_number]
      for _, return_value_type in ipairs(return_value_types) do
        statement[return_value_type] = statement[return_value_type] or nested_segment[return_value_type]
      end
    end
  end

  -- Strengthen the estimates for all segments that contain unrecognized statements that may return independently of their branches.
  for _, called_function_or_variant in ipairs(results.statement_analysis.called_functions_and_variants) do
    local segment, statement = table.unpack(called_function_or_variant)
    if statement.type ~= FUNCTION_CALL and may_return_outside_tf_branches(segment, statement) then
      assert(statement.type == OTHER_STATEMENT)
      for _, return_value_type in ipairs(return_value_types) do
        segment[return_value_type] = true
      end
      -- For replacement text segments, also update the estimate for the parent function definition statement(s).
      if segment.type == REPLACEMENT_TEXT then
        for _, parent_statement in ipairs(segment.parent_statements or {}) do
          for _, return_value_type in ipairs(return_value_types) do
            parent_statement[return_value_type] = true
          end
        end
      end
    end
  end
end

return {
  determine_expandability = _determine_expandability,
  format_expandability_reason = format_expandability_reason,
  get_function_calls = get_function_calls,
  get_function_definitions = get_function_definitions,
  get_all_tf_branches = get_all_tf_branches,
  get_all_tf_branches_for = get_all_tf_branches_for,
  is_confused = is_confused,
  may_return_outside_tf_branches = may_return_outside_tf_branches,
  name = "semantic analysis",
  name_types = name_types,
  outputs = {
    file_local = {
      "direct_conditional_function_definitions",
      "function_and_variant_definitions",
      "statements",
    },
    group_wide = {
      "definite_function_calls",
      "function_calls",
    },
  },
  segment_types = new_segment_types,
  statement_types = statement_types,
  statement_confidences = statement_confidences,
  statement_subtypes = statement_subtypes,
  substeps = {
    collect_statements,
    analyze_group_wide_statements,
    detect_user_defined_function_calls,
    weaken_orphaned_latex3_function_definition_expandability,
    determine_expandability,
    report_issues,
    determine_function_calls_for_definitions,
    determine_variable_uses_for_declarations,
    determine_maybe_multiply_declared_variables,
    determine_maybe_multiply_defined_functions,
    determine_maybe_used_functions_and_variables,
    strengthen_return_value_estimates,
  },
}
