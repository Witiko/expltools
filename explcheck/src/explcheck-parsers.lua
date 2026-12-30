-- Common LPEG parsers used by different modules of the static analyzer explcheck.

local get_option = require("explcheck-config").get_option

local lpeg = require("lpeg")
local P, R, S = lpeg.P, lpeg.R, lpeg.S
local C, Cb, Cc, Cg, Cp, Cs, Ct, Cmt = lpeg.C, lpeg.Cb, lpeg.Cc, lpeg.Cg, lpeg.Cp, lpeg.Cs, lpeg.Ct, lpeg.Cmt

-- Base parsers
---- Generic
local any = P(1)
local eof = -any
local fail = P(false)
local success = P(true)

---- Tokens
local ampersand = P("&")
local backslash = P([[\]])
local slash = P("/")
local circumflex = P("^")
local colon = P(":")
local comma = P(",")
local control_character = R("\x00\x1F") + P("\x7F")
local dash = P("-")
local dollar_sign = P("$")
local form_feed = P("\x0C")
local hash_sign = P("#")
local lbrace = P("{")
local lbracket = P("[")
local letter = R("AZ", "az")
local percent_sign = P("%")
local rbrace = P("}")
local rbracket = P("]")
local tilde = P("~")
local underscore = P("_")
local decimal_digit = R("09")
local lowercase_hexadecimal_digit = decimal_digit + R("af")
local lower_half_ascii_character = R("\x00\x3F")
local upper_half_ascii_character = R("\x40\x7F")

---- Spacing
local newline = (
  P("\n")
  + P("\r\n")
  + P("\r")
)
local linechar = any - newline
local space = P(" ")
local tab = P("\t")

---- Repeated characters
local function repetition(parser, n)
  local result = success
  for _ = 1, n do
    result = result * parser
  end
  return result
end

---- Back-references
local function same_character(capturing_parser, group_capture_name)
  return Cmt(
    (
      capturing_parser
      * Cb(group_capture_name)
    ),
    function(_, _, captured_character, previous_character)
      return captured_character == previous_character
    end
  )
end

---- Comma-lists
local function comma_list(item_parser)
  return Ct(
    eof
    + Cs(item_parser)
    * (
      comma * Cs(item_parser)
    )^0
    * comma^-1
  )
end

-- Intermediate parsers
---- Default expl3 category code table, corresponds to `\c_code_cctab` in expl3
local expl3_endlinechar = ' '
local expl3_catcodes = {
  [0] = backslash,  -- escape character
  [1] = lbrace,  -- begin grouping
  [2] = rbrace,  -- end grouping
  [3] = dollar_sign,  -- math shift
  [4] = ampersand,  -- alignment tab
  [5] = newline,  -- end of line
  [6] = hash_sign,  -- parameter
  [7] = circumflex,  -- superscript
  [8] = fail,  -- subscript
  [9] = space + tab,  -- ignored character
  [10] = tilde,  -- space
  [11] = letter + colon + underscore,  -- letter
  [13] = form_feed,  -- active character
  [14] = percent_sign,  -- comment character
  [15] = control_character - newline,  -- invalid character
}
expl3_catcodes[12] = any  -- other
for catcode = 0, 15 do
  local parser = expl3_catcodes[catcode]
  if catcode ~= 12 then
    expl3_catcodes[12] = expl3_catcodes[12] - parser
  end
end

local determine_expl3_catcode = fail
for catcode = 0, 15 do
  local parser = expl3_catcodes[catcode]
  determine_expl3_catcode = (
    determine_expl3_catcode
    + parser
    / function()
      return catcode
    end
  )
end

---- Syntax recognized by TeX's input and token processors
local optional_spaces = expl3_catcodes[9]^0
local optional_spaces_and_newline = (
  optional_spaces
  * (
    newline
    * optional_spaces
  )^-1
)
local blank_line = (
  optional_spaces
  * newline
)
local blank_or_empty_last_line = (
  optional_spaces
  * (
    newline
    + eof
  )
)
local tex_line = (
  (
    (
      linechar
      - (expl3_catcodes[9] * #blank_or_empty_last_line)
    )^1
    * (
      blank_or_empty_last_line / ""
    )
  )
  + (
    (
      linechar
      - (expl3_catcodes[9] * #blank_line)
    )^0
    * (
      blank_line / ""
    )
  )
)
local tex_lines = Ct(
  Ct(
    Cp()
    * Cs(tex_line)
    * Cp()
  )^0
)

local double_superscript_convention = (
  Cmt(
    C(expl3_catcodes[7]),
    function(input, position, capture)
      if input:sub(position, position) == capture then
        return position + 1
      else
        return nil
      end
    end
  )
  * (
    C(lowercase_hexadecimal_digit * lowercase_hexadecimal_digit)
    / function(hexadecimal_digits)
      return string.char(tonumber(hexadecimal_digits, 16)), 4
    end
    + C(lower_half_ascii_character)
    / function(character)
      return string.char(string.byte(character) + 64), 3
    end
    + C(upper_half_ascii_character)
    / function(character)
      return string.char(string.byte(character) - 64), 3
    end
  )
)

---- Arguments and argument specifiers
local argument = (
  expl3_catcodes[1]
  * (any - expl3_catcodes[2])^0
  * expl3_catcodes[2]
)

local N_type_argument_specifier = S("NV")
local n_type_argument_specifier = S("ncvoxefTF")
local x_type_argument_specifier = S("x")
local defined_csname_argument_specifier = S("Nc")
local expansionless_argument_specifier = S("NVnTF")
local parameter_argument_specifier = S("p")
local weird_argument_specifier = S("w")
local do_not_use_argument_specifier = S("D")
local N_or_n_type_argument_specifier = (
  N_type_argument_specifier
  + n_type_argument_specifier
)
local N_or_n_type_argument_specifiers = (
  N_or_n_type_argument_specifier^0
  * eof
)
local argument_specifier = (
  N_type_argument_specifier
  + n_type_argument_specifier
  + parameter_argument_specifier
  + weird_argument_specifier
  + do_not_use_argument_specifier
)
local argument_specifiers = (
  argument_specifier^0
  * eof
)
local variant_argument_specifiers = (
  comma_list(argument_specifier^0)
  * eof
)

local function any_argument_specifiers(parser)
  return (any - parser)^0 * parser
end

local x_type_argument_specifiers = any_argument_specifiers(x_type_argument_specifier)
local do_not_use_argument_specifiers = any_argument_specifiers(do_not_use_argument_specifier)

local compatible_argument_specifiers = (
  P("N") * Cc({"N", "c"})
  + P("n") * Cc({"n", "o", "V", "v", "f", "e", "x"})
  + Ct(C(S("TFp")))
  + Cc({})
)
local deprecated_argument_specifiers = (
  P("n") * Cc({"N", "c"})
  + P("N") * Cc({"n", "o", "V", "v", "f", "e", "x"})
  + Cc({})
)

---- Expl3 control sequence names
local expl3_function_csname = (
  (underscore * underscore)^-1 * letter^1  -- module
  * underscore
  * letter * (letter + underscore)^0  -- description
  * colon
  * argument_specifier^0  -- argspec
  * #(eof + -letter)
)

local any_type = C(
  letter^1  -- type
  * #(
    eof
    + (
      any
      - letter
      - underscore
      - colon
    )
  )
)
local expl3_variable_or_constant_csname_prefix = (
  S("cgl")  -- scope
  * underscore
  * (
    letter * (letter + underscore * -#any_type)^0  -- just description
    + underscore^-1 * letter^1  -- module
    * underscore
    * letter * (letter + underscore * -#any_type)^0  -- description
  )
  * underscore
)
local any_expl3_variable_or_constant_csname = expl3_variable_or_constant_csname_prefix * any_type

local expl3like_material = (
  expl3_catcodes[0]
  * (
    expl3_function_csname
    + any_expl3_variable_or_constant_csname
  )
  / 0
)

local expl3_expandable_variable_or_constant_type = (
  P("bitset")
  + P("clist")
  + P("dim")
  + P("fp") * -#P("array")
  + P("int") * -#P("array")
  + P("muskip")
  + P("skip")
  + P("str")
  + P("tl")
  + P("toks")
)
local expl3_unexpandable_variable_or_constant_type = (
  P("bool")
  + P("cctab")
  + S("hv")^-1 * P("box")
  + P("coffin")
  + P("flag")
  + P("fparray")
  + P("intarray")
  + P("io") * S("rw")
  + P("keyval")
  + P("prop")
  + P("quark")
  + P("regex")
  + P("scan")
  + P("seq")
)

local expl3_variable_or_constant_type = (
  expl3_expandable_variable_or_constant_type
  + expl3_unexpandable_variable_or_constant_type
)

local expl3_data_only_variable_or_constant_type = (
  P("bool")
  + P("dim")
  + P("fp")
  + P("int")
  + P("muskip")
  + P("skip")
  + P("str")
)
local expl3_data_only_variable_or_constant_csname = (
  expl3_variable_or_constant_csname_prefix
  * expl3_data_only_variable_or_constant_type
  * eof
)

local expl3_unexpandable_variable_or_constant_csname = (
  (
    -#(expl3_unexpandable_variable_or_constant_type * eof)
    * (any - underscore)^0
    * underscore
  )^0
  * C(expl3_unexpandable_variable_or_constant_type)
  * eof
)

local expl3_conditional_function_return_csname = (
  P("prg_return_")
  * (
    P("true") * Cc(true)
    + P("false") * Cc(false)
  )
  * colon
  * eof
)

local expl3_sort_return_csname = (
  P("sort_return_")
  * C(P("same") + P("swapped"))
  * colon
  * eof
)

local expl3_well_known_prefixes = (
  expl3_variable_or_constant_type
  + P("benchmark")
  + P("char")
  + P("codepoint")
  + S("hv") * P("coffin")
  + P("color")
  + P("cs")
  + P("debug")
  + P("draw")
  + P("exp")
  + P("file")
  + P("graphics")
  + P("graph")  -- part of the lt3graph package
  + P("group")
  + P("hook")  -- part of the lthooks module
  + P("if")
  + P("keys")
  + P("keyval")
  + P("legacy")
  + P("lua")
  + P("mark")  -- part of the ltmarks module
  + P("mode")
  + P("msg")
  + P("opacity")
  + P("para")  -- part of the ltpara module
  + P("pdf")
  * (
    P("annot")  -- part of the l3pdfannot module
    + P("dict")  -- part of the l3pdfdict module
    + P("field")  -- part of the l3pdffield module
    + P("file")  -- part of the l3pdffile module
    + P("management")  -- part of the l3pdfmanagement module
    + P("meta")  -- part of the l3pdfmeta module
    + P("xform")  -- part of the l3pdfxform module
  )^0
  + P("peek")
  + P("prg")
  + P("property")  -- part of the ltproperties module
  + P("quark")
  + P("reverse_if")
  + P("scan")
  + P("socket")  -- part of the ltsockets module
  + P("sort")
  + P("sys")
  + P("tag")  -- part of the tagpdf package
  + P("text")
  + P("token")
  + P("use")
  + P("withargs")  -- part of the withargs package
)

local latex3_prefixes_cache = {}
local function latex3_prefixes(options, pathname)
  local l3prefixes_max_first_registered_date = get_option("l3prefixes_max_first_registered_date", options, pathname)
  assert(l3prefixes_max_first_registered_date ~= nil)
  if latex3_prefixes_cache[l3prefixes_max_first_registered_date] == nil then
    local latex3 = require("explcheck-latex3")
    latex3_prefixes_cache[l3prefixes_max_first_registered_date] = Cmt(
      latex3.prefixes,
      function(_, _, maybe_first_registered_date)
        return (
          not l3prefixes_max_first_registered_date  -- no maximum first registered date has been specified by us
          or maybe_first_registered_date ~= nil  -- actual first registered date has been specified in the file "l3prefixes.csv"
          and maybe_first_registered_date <= l3prefixes_max_first_registered_date  -- and this actual date is less than our maximum
        )
      end
    )
  end
  assert(latex3_prefixes_cache[l3prefixes_max_first_registered_date] ~= nil)
  return latex3_prefixes_cache[l3prefixes_max_first_registered_date]
end

local latex3_csname_cache = {}
local function latex3_csname(definition_type, options, pathname)
  local latex3_definitions_max_added_date = get_option("latex3_definitions_max_added_date", options, pathname)
  assert(latex3_definitions_max_added_date ~= nil)
  if latex3_csname_cache[definition_type] == nil or latex3_csname_cache[definition_type][latex3_definitions_max_added_date] == nil then
    local latex3 = require("explcheck-latex3")
    if latex3_csname_cache[definition_type] == nil then
      latex3_csname_cache[definition_type] = {}
    end
    latex3_csname_cache[definition_type][latex3_definitions_max_added_date] = (
      Cg(latex3.definitions[definition_type], "definition")
      * Cmt(
        Cb("definition"),
        function(_, _, definition)
          return (
            not latex3_definitions_max_added_date  -- no maximum added date has been specified by us
            or definition ~= nil and definition.added ~= nil  -- actual added date has been specified in "l3*.dtx" files
            and definition.added <= latex3_definitions_max_added_date  -- and this actual date is less than our maximum
          )
        end
      )
      * Cb("definition")
    )
  end
  assert(latex3_csname_cache[definition_type] ~= nil)
  assert(latex3_csname_cache[definition_type][latex3_definitions_max_added_date] ~= nil)
  return latex3_csname_cache[definition_type][latex3_definitions_max_added_date]
end

local too_recent_latex3_csname_cache = {}
local function too_recent_latex3_csname(latex3_definitions_max_added_date)
  if not latex3_definitions_max_added_date then  -- no maximum added date has been specified by us
    return fail  -- no csname is too recent
  end
  assert(latex3_definitions_max_added_date ~= nil)
  if too_recent_latex3_csname_cache[latex3_definitions_max_added_date] == nil then
    local latex3 = require("explcheck-latex3")
    too_recent_latex3_csname_cache[latex3_definitions_max_added_date] = (
      Cg(latex3.definitions["function"] + latex3.definitions["variable"], "definition")
      * Cmt(
        Cb("definition"),
        function(_, _, definition)
          return (
            definition ~= nil and definition.added ~= nil  -- actual added date has been specified in "l3*.dtx" files
            and definition.added > latex3_definitions_max_added_date  -- and this actual date is more than our maximum
          )
        end
      )
      * Cb("definition")
    )
  end
  assert(too_recent_latex3_csname_cache[latex3_definitions_max_added_date] ~= nil)
  return too_recent_latex3_csname_cache[latex3_definitions_max_added_date]
end

local function expl3_well_known_csname(options, pathname)
  local imported_prefixes = get_option('imported_prefixes', options, pathname)
  local defined_csnames = get_option('defined_csnames', options, pathname)

  local other_prefixes = fail
  for _, prefix_text in ipairs(imported_prefixes) do
    other_prefixes = (
      other_prefixes +
      #(P(prefix_text) * (underscore + colon))
      * P(prefix_text)
    )
  end
  local _latex3_prefixes = latex3_prefixes(options, pathname)
  local prefix = (
    #(expl3_well_known_prefixes * (underscore + colon))
    * expl3_well_known_prefixes
    + #(_latex3_prefixes * (underscore + colon))
    * _latex3_prefixes
    + other_prefixes
  )

  local defined_csname
  if #defined_csnames > 0 then
    local defined_csname_index = {}
    for _, csname in ipairs(defined_csnames) do
      defined_csname_index[csname] = true
    end
    defined_csname = Cmt(
      C(any^1),
      function(_, _, csname)
        return defined_csname_index[csname] == true
      end
    )
  else
    defined_csname = fail
  end

  local well_known_function_csname = (
    P("__")^-1
    * prefix
    * (
      underscore
      * (any - colon)^0
    )^0
    * colon
    + latex3_csname("function", options, pathname)
  )
  local well_known_variable_or_constant_csname = (
    S("cgl")  -- scope
    * underscore
    * underscore^-1
    * prefix
    * underscore
    + latex3_csname("variable", options, pathname)
  )

  return (
    P("q_no_value")
    + defined_csname
    + well_known_function_csname
    + well_known_variable_or_constant_csname
  )
end

local expl3_deprecated_csname_cache = {}
local function expl3_deprecated_csname(l3obsolete_max_deprecated_date)
  assert(l3obsolete_max_deprecated_date ~= nil)
  if expl3_deprecated_csname_cache[l3obsolete_max_deprecated_date] == nil then
    local latex3 = require("explcheck-latex3")
    expl3_deprecated_csname_cache[l3obsolete_max_deprecated_date] = Cmt(
      latex3.obsolete.deprecated_csname,
      function(_, _, maybe_deprecated_date)
        return (
          not l3obsolete_max_deprecated_date  -- no maximum deprecation date has been specified by us
          or maybe_deprecated_date  -- actual deprecation date has been specified in the file `l3obsolete.txt`
          and maybe_deprecated_date <= l3obsolete_max_deprecated_date  -- and this actual date is less than our maximum
        )
      end
    )
  end
  assert(expl3_deprecated_csname_cache[l3obsolete_max_deprecated_date] ~= nil)
  return expl3_deprecated_csname_cache[l3obsolete_max_deprecated_date]
end

local function expl3_csname_history(csname)
  local latex3 = require("explcheck-latex3")
  local added_date, updated_date
  local added_or_updated_match
  added_or_updated_match = lpeg.match(latex3.definitions["function"], csname)
  if added_or_updated_match == nil then
    added_or_updated_match = lpeg.match(latex3.definitions["variable"], csname)
  end
  if added_or_updated_match ~= nil and type(added_or_updated_match) == "table" then
    added_date = added_or_updated_match.added
    updated_date = added_or_updated_match.updated
  end
  local deprecated_date = lpeg.match(latex3.obsolete.deprecated_csname, csname)
  return added_date, updated_date, deprecated_date
end

local expl3like_function_with_underscores_csname = (
  underscore^0
  * letter^1
  * underscore  -- a csname with at least one underscore in the middle
  * (letter + underscore)^1
  * (
    colon
    * letter^0
  )^-1
  * eof
)
local expl3like_function_csname = (
  underscore^0
  * letter^1
  * (letter + underscore)^0
  * colon  -- a csname with at least one colon at the end
  * letter^0
  * eof
)
local expl3like_csname = (
  expl3like_function_with_underscores_csname
  + expl3like_function_csname
)

local expl3_function_with_boolean_expression_argument_csname = (
  P("bool")
  * underscore
  * (
    P("g")^-1 * P("set:") * defined_csname_argument_specifier * P("n") * Cc({2})
    + P("const:") * defined_csname_argument_specifier * P("n") * Cc({2})
    + P("do_until:n") * Cc({1})
    + P("do_while:n") * Cc({1})
    + P("if") * P("_p")^-1 * P(":n") * Cc({1})
    + P("lazy_all") * P("_p")^-1 * P(":n") * Cc({1})
    + P("lazy_and") * P("_p")^-1 * P(":nn") * Cc({1, 2})
    + P("lazy_any") * P("_p")^-1 * P(":n") * Cc({1})
    + P("lazy_or") * P("_p")^-1 * P(":nn") * Cc({1, 2})
    + P("lazy_xor") * P("_p")^-1 * P(":nn") * Cc({1, 2})
    + P("log:n") * Cc({1})
    + P("show:n") * Cc({1})
    + P("not_p:n") * Cc({1})
    + P("to_str:n") * Cc({1})
    + P("until_do:n") * Cc({1})
    + P("while_do:n") * Cc({1})
  )
  + P("debug_assert:nn") * Cc({2})
  + Cc({})
)

local expl3_function_with_comparison_code_argument_csname = (
  (P("tl") + P("seq") + P("clist"))
  * underscore
  * P("g")^-1 * P("sort:")
  * defined_csname_argument_specifier
  * P("n")
  * eof
  * Cc({2})
  + Cc({})
)

---- Comments
local commented_line_letter = (
  linechar
  + newline
  - expl3_catcodes[0]
  - expl3_catcodes[9]
  - expl3_catcodes[14]
)
local function commented_line(closer)
  return (
    (
      commented_line_letter
      - closer
    )^1  -- initial state
    + (
      expl3_catcodes[0]  -- even backslash
      * (
        expl3_catcodes[0]
        + #closer
      )
    )^1
    + (
      expl3_catcodes[0]  -- odd backslash
      * (
        expl3_catcodes[9]
        + expl3_catcodes[14]
        + commented_line_letter
      )
    )
    + (
      #(
        expl3_catcodes[9]^1
        * -expl3_catcodes[14]
      )
      * expl3_catcodes[9]^1  -- spaces
    )
  )^0
  * (
    #(
      expl3_catcodes[9]^0
      * expl3_catcodes[14]
    )
    * Cp()
    * (
      (
        expl3_catcodes[9]^0
        * expl3_catcodes[14]  -- comment
        * linechar^0
        * Cp()
        * closer
        * (
          #blank_line  -- blank line
          + expl3_catcodes[9]^0  -- leading spaces
        )
      )
    )
    + closer
  )
end

local commented_lines = Ct(
  commented_line(newline)^0
  * commented_line(eof)
  * eof
  + eof
)

------ Explcheck issues
local issue_code_prefix = (
  S("EeSsTtWw")
  * decimal_digit^-3
)
local ignored_issues = (
  optional_spaces
  * Cp()
  * expl3_catcodes[14]
  * (
    optional_spaces
    * expl3_catcodes[14]
  )^0
  * optional_spaces
  * P("noqa")
  * Ct(
    P(":")
    * optional_spaces
    * (
      Cs(issue_code_prefix)
      * optional_spaces
      * comma
      * optional_spaces
    )^0
    * Cs(issue_code_prefix)
    * optional_spaces
    + optional_spaces
  )
  * eof
)

---- Standard delimiters
local provides = (
  expl3_catcodes[0]
  * P("ProvidesExpl")
  * (
      P("Package")
      + P("Class")
      + P("File")
    )
  * repetition(optional_spaces_and_newline * argument, 4)
)
local expl_syntax_on = expl3_catcodes[0] * P("ExplSyntaxOn")
local expl_syntax_off = expl3_catcodes[0] * P("ExplSyntaxOff")
local endinput = (
  expl3_catcodes[0]
  * (
    P("tex_endinput:D")
    + P("endinput")
    + P("file_input_stop:")
  )
)

---- Commands that specify the minimum required version of LaTeX3 definitions.
local normalized_version_date = (
  -- Required format/package/document class version date, modeled after the `\pkgcls@parse@date@arg` LaTeX2e command.
  -- See <https://mirrors.ctan.org/macros/latex/base/source2e.pdf>.
  P("=")^-1  -- treat =YYYY-MM-DD (roll back to this exact version) and YYYY-MM-DD (require this version or later) as equivalent
  * C(repetition(decimal_digit, 4))  -- YYYY
  * Cg(C(slash + dash), "separator")
  * C(repetition(decimal_digit, 2))  -- MM
  * same_character(C(slash + dash), "separator")
  * C(repetition(decimal_digit, 2))  -- DD
  / function(year, month, date_of_month)
    return string.format("%s-%s-%s", year, month, date_of_month)
  end
)
local requires_expl3_package_with_version = (
  C(
    expl3_catcodes[0]
    * (
      P("RequirePackage") * P("WithOptions")^-1
      + P("usepackage")
    )
  )
  / "%1{expl3}[...]"
  * optional_spaces_and_newline
  * (  -- optional package options
    lbracket
    * (any - rbracket)^0
    * rbracket
  )^-1
  * optional_spaces_and_newline
  * expl3_catcodes[1]  -- comma-list of packages
  * Cmt(
    comma_list(
      (
        optional_spaces_and_newline
        / ""
      )
      * (
        P("expl3")
        + (
          -#(
            optional_spaces_and_newline
            * (
              comma
              + expl3_catcodes[2]
            )
          )
          * any
        )^0
      )
      * (
        optional_spaces_and_newline
        / ""
      )
    ),
    function(_, _, package_names)
      for _, package_name in ipairs(package_names) do
        if package_name == "expl3" then
          return true
        end
      end
      return false
    end
  )
  * expl3_catcodes[2]
  * optional_spaces_and_newline
  * lbracket  -- minimum date
  * optional_spaces_and_newline
  * normalized_version_date
  * optional_spaces_and_newline
  * rbracket
)
local needs_latex3_format_with_version = (
  C(
    expl3_catcodes[0]
    * P("NeedsTeXFormat")
  )
  / "%1{LaTeX2e}[...]"
  * optional_spaces_and_newline
  * expl3_catcodes[1]
  * optional_spaces_and_newline
  * P("LaTeX2e")
  * optional_spaces_and_newline
  * expl3_catcodes[2]
  * optional_spaces_and_newline
  * lbracket  -- minimum date
  * optional_spaces_and_newline
  * Cg(normalized_version_date, "date")
  * Cmt(
    Cb("date"),
    function(_, _, date)
      return date >= "2020-02-02"  -- earlier LaTeX2e formats did not include LaTeX3
    end
  )
  * Cb("date")
  * optional_spaces_and_newline
  * rbracket
)

local requires_latex3_version = (
  requires_expl3_package_with_version
  + needs_latex3_format_with_version
)

---- Commands from LaTeX style files
local latex_style_file_csname = (
  -- LaTeX2e package writer commands
  -- See <https://www.latex-project.org/help/documentation/clsguide.pdf>.
  P("AddToHook")
  + P("AtBeginDocument")
  + P("AtEndDocument")
  + P("AtEndOfClass")
  + P("AtEndOfPackage")
  + P("BCPdata")
  + P("CheckCommand")
  + P("ClassError")
  + P("ClassInfo")
  + P("ClassWarning")
  + P("ClassWarningNoLine")
  + P("CurrentOption")
  + P("DeclareInstance")
  + P("DeclareKeys")
  + P("DeclareOption")
  + P("DeclareRobustCommand")
  + P("DeclareTemplateCode")
  + P("DeclareTemplateInterface")
  + P("DeclareUnknownKeyHandler")
  + P("ExecuteOptions")
  + P("IfClassAtLeastTF")
  + P("IfClassLoadedTF")
  + P("IfClassLoadedWithOptionsTF")
  + P("IfFileAtLeastTF")
  + P("IfFileExists")
  + P("IfFileLoadedTF")
  + P("IfFormatAtLeastTF")
  + P("IfPackageAtLeastTF")
  + P("IfPackageLoadedTF")
  + P("IfPackageLoadedWithOptionsTF")
  + P("InputIfFileExists")
  + P("LinkTargetOff")
  + P("LinkTargetOn")
  + P("LoadClass")
  + P("LoadClassWithOptions")
  + P("MakeLinkTarget")
  + P("MakeLowercase")
  + P("MakeTitlecase")
  + P("MakeUppercase")
  + P("MessageBreak")
  + P("NeedsTeXFormat")
  + P("NewDocumentCommand")
  + P("NewDocumentEnvironment")
  + P("NewProperty")
  + P("NewTemplateType")
  + P("NextLinkTarget")
  + P("OptionNotUsed")
  + P("PackageError")
  + P("PackageInfo")
  + P("PackageWarning")
  + P("PackageWarningNoLine")
  + P("PassOptionsToClass")
  + P("PassOptionsToPackage")
  + P("ProcessKeyOptions")
  + P("ProcessOptions")
  + P("ProvidesClass")
  + P("ProvidesFile")
  + P("ProvidesPackage")
  + P("RecordProperties")
  + P("RefProperty")
  + P("RefUndefinedWarn")
  + P("RequirePackage") * P("WithOptions")^-1
  + P("SetKeys")
  + P("SetProperty")
  + P("UseInstance")
  -- LaTeX3 package writer commands
  + P("ProvidesExplClass")
  + P("ProvidesExplPackage")
  -- Other LaTeX2e commands
  -- See <http://mirrors.ctan.org/macros/latex/base/source2e.pdf>.
  + P("@gobble")
  + P("@ifpackagelater")
  + P("@ifpackageloaded")
)

local latex_style_file_content = (
  (
    any
    - #(
      expl3_catcodes[0]
      * latex_style_file_csname
    )
  )^0
  * expl3_catcodes[0]
  * latex_style_file_csname
)

---- Argument expansion functions from the module l3expan
local expl3_expansion_csname = (
  P("exp")
  * underscore
  * letter * (letter + underscore)^0
  * colon
)

---- Functions and conditional functions
------ Function definitions
local expl3_function_definition_type_signifier = (
  P("new") * Cc(true) * Cc(true)  -- definition
  + (  -- assignment
    Cc(false)
    * (
      P("gset") * Cc(true)  -- global
      + P("set") * Cc(false)  -- local
    )
  )
)
local expl3_direct_function_definition_csname = (
  (
    P("cs_") * Cc(false)  -- non-conditional function
    * (
      P("generate_from_arg_count") * Cc(false)  -- indirect application of a creator function
      + Cc(true) * expl3_function_definition_type_signifier  -- direct application of a creator function
      * (P("_protected") * Cc(true) + Cc(false))
      * (P("_nopar") * Cc(true) + Cc(false))
    )
    + P("prg_") * Cc(true)  -- conditional function
    * Cc(true)  -- conditional functions don't support indirect application of a creator function
    * expl3_function_definition_type_signifier
    * (P("_protected") * Cc(true) + Cc(false))
    * Cc(false)  -- conditional functions cannot be "nopar"
    * P("_conditional")
  )
  * colon
  * argument_specifier
)
local expl3_indirect_function_definition_csname = (
  (
    P("cs_") * Cc(false)  -- non-conditional function
    * expl3_function_definition_type_signifier
    * P("_eq")
    + P("prg_") * Cc(true)  -- conditional function
    * expl3_function_definition_type_signifier
    * P("_eq_conditional")
  )
  * colon
  * repetition(argument_specifier, 2)
)
local expl3_function_definition_csname = Ct(
  Cc(true) * expl3_direct_function_definition_csname
  + Cc(false) * expl3_indirect_function_definition_csname
)

------ Function undefinitions
local expl3_function_undefinition_csname = (
  P("cs_undefine")
  * colon
  * argument_specifier
)

------ Generating function variants
local expl3_function_variant_definition_csname = Ct(
  (
    -- A non-conditional function
    P("cs_generate_variant") * Cc(false)
    -- A conditional function
    + P("prg_generate_conditional_variant") * Cc(true)
  )
  * colon
  * S("Nc")
)

------ Function calls with Lua arguments
local expl3_function_call_with_lua_code_argument_csname = Ct(
  P("lua")
  * underscore
  * (
    P("now")
    + P("shipout")
  )
  * colon
  * S("noex")
  * eof
  * Cc(1)
  + success
)

------ Conditions in a conditional function definition
local condition = (
  P("p")
  + P("T") * P("F")^-1
  + P("F")
)
local conditions = (
  comma_list(condition)
  * eof
)

---- Variables and constants
------ Variable names
local expl3_variable_or_constant_csname = (
  S("cgl")  -- scope
  * underscore
  * (
    underscore^-1 * letter^1  -- module
    * underscore
    * letter * (letter + underscore * -#(expl3_variable_or_constant_type * eof))^0  -- description
  )
  * underscore
  * expl3_variable_or_constant_type  -- type
  * eof
)
local expl3_variable_or_constant_csname_scope = (
  C(S("cgl"))  -- scope
  * underscore
)
local expl3_variable_or_constant_csname_type = (
  (any - underscore)^0  -- scope
  * underscore^1
  * (any - underscore)^1  -- module and description
  * (any - #(underscore * expl3_variable_or_constant_type * eof))^0
  * underscore
  * C(expl3_variable_or_constant_type)  -- type
  * eof
)
local expl3_scratch_variable_csname = (
  S("gl")
  * underscore
  * P("tmp") * S("ab")
  * underscore
  * expl3_variable_or_constant_type
  * eof
)
local expl3_quark_or_scan_mark_csname = (
  S("qs")
  * underscore
)

------ Variable declarations
local expl3_variable_declaration_csname = Ct(
  C(expl3_variable_or_constant_type)
  * underscore
  * (
    P("g")^-1
    * (
      P("zero")
      + P("clear")
    )
    * underscore
  )^-1
  * P("new")
  * P("_linked")^-1
  * colon
)

------ Variable and constant definitions
local expl3_variable_definition_csname = Ct(
  Cg(expl3_variable_or_constant_type, "variable_type")
  * Cb("variable_type")
  * underscore
  * (
    Cc(true)^-2  -- constant definition
    * P("const")
    + Cc(false)  -- variable definition
    * (
      P("gset") * Cc(true)  -- global
      + P("set") * Cc(false)  -- local
    )
  )
  * P("_linked")^-1
  * Cg(Cb("variable_type"), "base_variable_type")
  * (
    underscore
    * (
      P("eq")
      + P("from")
      * underscore
      * Cg(expl3_variable_or_constant_type, "base_variable_type")
    )
    * P(":")
    * defined_csname_argument_specifier
    * (
      Cc(false)  -- indirect
      * defined_csname_argument_specifier
      + Cc(true)  -- direct
    )
    + Cc(true)  -- direct
    * P(":")
  )
  * Cb("base_variable_type")
)

------ Variable and constant use
local expl3_variable_use_csname = Ct(
  C(expl3_variable_or_constant_type)
  * underscore
  * C(
    P("count")
    + P("open")
    + P("show")
    + P("use")
    + P("log")
  )
  * P(":")
)

---- Messages
------ Message names
local function expl3_well_known_message_name(options, pathname)
  local imported_prefixes = get_option('imported_prefixes', options, pathname)

  local other_prefixes = fail
  for _, prefix_text in ipairs(imported_prefixes) do
    other_prefixes = (
      other_prefixes
      + #(P(prefix_text) * slash)
      * P(prefix_text)
    )
  end
  local _latex3_prefixes = latex3_prefixes(options, pathname)
  return (
    #(expl3_well_known_prefixes * slash)
    * expl3_well_known_prefixes
    + #(_latex3_prefixes * slash)
    * _latex3_prefixes
    + other_prefixes
  )
end

------ Message definitions
local expl3_message_definition = (
  P("msg")
  * underscore
  * (
    P("new")
    + P("g")^-1
    * P("set")
  )
  * colon
)

------ Message use
local expl3_message_use = (
  P("msg")
  * underscore
  * (
    P("none")
    + P("show")
    + P("term")
    + P("log")
    + P("info")
    + P("note")
    + P("warning")
    + P("error")
    + P("expandable_error")
    + P("critical")
    + P("fatal")
  )
  * colon
)

return {
  any = any,
  any_expl3_variable_or_constant_csname = any_expl3_variable_or_constant_csname,
  argument_specifiers = argument_specifiers,
  commented_lines = commented_lines,
  compatible_argument_specifiers = compatible_argument_specifiers,
  condition = condition,
  conditions = conditions,
  decimal_digit = decimal_digit,
  deprecated_argument_specifiers = deprecated_argument_specifiers,
  determine_expl3_catcode = determine_expl3_catcode,
  do_not_use_argument_specifiers = do_not_use_argument_specifiers,
  double_superscript_convention = double_superscript_convention,
  endinput = endinput,
  eof = eof,
  expansionless_argument_specifier = expansionless_argument_specifier,
  expl3_catcodes = expl3_catcodes,
  expl3_conditional_function_return_csname = expl3_conditional_function_return_csname,
  expl3_csname_history = expl3_csname_history,
  expl3_data_only_variable_or_constant_csname = expl3_data_only_variable_or_constant_csname,
  expl3_data_only_variable_or_constant_type = expl3_data_only_variable_or_constant_type,
  expl3_deprecated_csname = expl3_deprecated_csname,
  expl3_endlinechar = expl3_endlinechar,
  expl3_expansion_csname = expl3_expansion_csname,
  expl3_function_call_with_lua_code_argument_csname = expl3_function_call_with_lua_code_argument_csname,
  expl3_function_csname = expl3_function_csname,
  expl3_function_definition_csname = expl3_function_definition_csname,
  expl3_function_undefinition_csname = expl3_function_undefinition_csname,
  expl3_function_variant_definition_csname = expl3_function_variant_definition_csname,
  expl3_function_with_boolean_expression_argument_csname = expl3_function_with_boolean_expression_argument_csname,
  expl3_function_with_comparison_code_argument_csname = expl3_function_with_comparison_code_argument_csname,
  expl3like_csname = expl3like_csname,
  expl3like_function_csname = expl3like_function_csname,
  expl3like_material = expl3like_material,
  expl3_message_definition = expl3_message_definition,
  expl3_message_use = expl3_message_use,
  expl3_quark_or_scan_mark_csname = expl3_quark_or_scan_mark_csname,
  expl3_scratch_variable_csname = expl3_scratch_variable_csname,
  expl3_sort_return_csname = expl3_sort_return_csname,
  expl3_unexpandable_variable_or_constant_csname = expl3_unexpandable_variable_or_constant_csname,
  expl3_variable_declaration_csname = expl3_variable_declaration_csname,
  expl3_variable_definition_csname = expl3_variable_definition_csname,
  expl3_variable_or_constant_csname = expl3_variable_or_constant_csname,
  expl3_variable_or_constant_csname_scope = expl3_variable_or_constant_csname_scope,
  expl3_variable_or_constant_csname_type = expl3_variable_or_constant_csname_type,
  expl3_variable_use_csname = expl3_variable_use_csname,
  expl3_well_known_csname = expl3_well_known_csname,
  expl3_well_known_message_name = expl3_well_known_message_name,
  expl_syntax_off = expl_syntax_off,
  expl_syntax_on = expl_syntax_on,
  fail = fail,
  ignored_issues = ignored_issues,
  latex3_csname = latex3_csname,
  latex_style_file_content = latex_style_file_content,
  linechar = linechar,
  newline = newline,
  N_or_n_type_argument_specifier = N_or_n_type_argument_specifier,
  N_or_n_type_argument_specifiers = N_or_n_type_argument_specifiers,
  n_type_argument_specifier = n_type_argument_specifier,
  N_type_argument_specifier = N_type_argument_specifier,
  provides = provides,
  requires_latex3_version = requires_latex3_version,
  space = space,
  success = success,
  tab = tab,
  tex_lines = tex_lines,
  too_recent_latex3_csname = too_recent_latex3_csname,
  variant_argument_specifiers = variant_argument_specifiers,
  x_type_argument_specifiers = x_type_argument_specifiers,
}
