# Changes

## expltools 2026-12-XX

### explcheck v0.26.0

#### New features

This version of explcheck has implemented the following new features:

- Perform return-value analysis for conditional functions (`\prg_return_true:`
  and `\prg_return_false:`) and sorting comparison code
  (`\sort_return_swapped:` and `\sort_return_same:`). (#240)

  This adds support for the following issues from the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. E513 (Conditional function with no return value)
  2. E514 (Comparison code with no return value)

- In the reaching definitions part of the flow analysis, draw dynamic
  `TF_BRANCH` and `TF_BRANCH_RETURN` edges for conditional user-defined
  function calls. (#190, #240)

  Control flow is now routed from the end of the function replacement text
  through the `T`- and `F`-branches to the statement following the function
  call. Implicit and unrepresented branches return directly from the
  replacement text to the caller.

  After the reaching definitions algorithm finishes, static branch edges
  superseded by dynamic branch edges are pruned. Delaying the pruning
  until after the fixed-point iterations preserves the convergence
  guarantees of the algorithm.

- Consider `T`- and `F`-branches of conditional function calls in the
  expandability and return-value analyses. (#240)

  In the semantic analysis, the branches of each conditional function call
  provide alternative sources of expandability support for the enclosing
  segment. Return values are not propagated from branches at this stage,
  since their reachability is not yet known.

  In the flow analysis, only potentially reachable branches provide
  expandability support and propagate possible return values to the
  enclosing segment, taking into account the pruning described above.

  After the return-value analysis finishes, dynamic branch edges for
  unreachable branches are pruned, including return edges for implicit
  branches.

- Improve the accuracy of confidence estimates in the reaching definitions
  analysis. (#240)

  Previously, different records of a reaching definition originating from
  the same statement could be treated as distinct reaching definitions,
  unnecessarily weakening their confidence to `MAYBE` when merging incoming
  paths in the flow graph.

#### Fixes

This version of explcheck has fixed the following problems:

- In the expandability analysis, correctly handle replacement-text segments
  with multiple parent statements. (#240)

  Previously, if the replacement text of a conditional function or predicate
  definition lost expandability, this change would only propagate to segments
  using the last control sequence defined by the corresponding
  `\prg_new_conditional:` statement rather than to segments using any of
  the defined control sequences.

- Correctly draw `TF_BRANCH_RETURN` edges for conditional branches spanning
  multiple chunks. (#240)

  Previously, these edges originated from the last chunk of the branch but
  used the statement number immediately following its first chunk.

- Fix implicit `NEXT_INTERESTING_STATEMENT` pseudo-edges for conditional
  function calls with separately analyzed boolean expressions. (#240)

  Previously, the implicit continuation bypassed the boolean expression.
  Now, if only one of the `T`- and `F`-branches is represented in the flow
  graph, the implicit pseudo-edge originates at the end of the boolean
  expression segment. If both branches are represented, the implicit
  pseudo-edge is omitted.

- Fix potential non-convergence in the reaching definitions algorithm. (#240)

  Previously, implicit `NEXT_INTERESTING_STATEMENT` pseudo-edges were omitted
  for definitely resolved `VARIABLE_USE` edges. This could cause the
  estimated dynamic edges and their confidences to oscillate indefinitely,
  as in the following expl3 code:

  ```tex
  \cs_new_protected:Nn \example_b:
    {
      \tl_use:N \c__example_c_tl
      \example_b:
    }

  \tl_const:Nn \c__example_c_tl
    { \cs_set_protected:Nn \example_b: { } }

  \example_b:
  ```

  These pseudo-edges are now retained with confidence `MAYBE`, as for
  `FUNCTION_CALL` edges.

- Fix potential non-termination when resolving indirect function and variable
  definitions and function variants. (#240)

  Previously, recording intermediate hops could modify reaching definitions
  shared by multiple paths, introducing cyclic chains of hops. Additionally,
  the indexing of intermediate function and variable definitions has been
  corrected.

- Ensure convergence of the inner and outer loops of the reaching definitions
  algorithm unless explicitly truncated. (#240)

  While the topology of the flow graph remains unchanged, the confidence
  of a dynamic edge may only be strengthened once and subsequently weakened
  once. Whenever new dynamic edges are discovered, these restrictions are
  reset for all edges.

  Similarly, in the inner loops, the confidence of a reaching definition
  after a statement may only be strengthened once and subsequently weakened
  once. These restrictions are reset locally whenever new incoming facts
  are discovered at the corresponding vertex of the flow graph.

- Correct the theoretical upper bounds on the number of inner and outer
  iterations of the reaching definitions algorithm. (#240)

  The new outer bound takes into account the number of potential
  correspondences between function calls and variable uses and their direct
  definitions, including those reachable through indirect definitions and
  function variants.

  The new inner bound takes into account the number of potential reaching
  definitions and the degrees of vertices in the flow graph.

  Both bounds account for changes in confidence estimates.

- In the return-value and expandability analyses, correctly handle function
  calls with only partially analyzed reaching definitions. (#240)

  Previously, the existence of dynamic function call edges could cause other
  reaching definitions without corresponding edges to be ignored.  This could
  result in underestimated return values and premature pruning of potentially
  reachable conditional branches.

  Return-value dependencies are now determined independently of the dynamic
  edges, and static branch edges are retained when not all potential
  definitions are represented by dynamic branch edges.

- In the return-value analysis, account for the possible execution of
  tokens stored in variables and constants. (#240)

- Correct the resolution of indirect definitions and function variants
  in the reaching definitions analysis. (#240)

  Previously, base definitions were resolved at the end of the enclosing
  macro-statement rather than immediately before the individual statement.
  Consequently, subsequent redefinitions within the same macro-statement
  could incorrectly affect the resolution of earlier indirect definitions.

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Remove the planned issue E514 (Conditional function with no return value)
  that duplicated the planned issue E513 with the same description. (#240)

  This shifts the identifiers of all subsequent planned issues down by one,
  including E515 (Comparison code with no return value), which is implemented
  in #240 under the new identifier E514.

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Link [blog post about reaching definitions and expandability][Expl3-Linter-13]
  from `README.md`. (40394ca)
- Link [blog post about return values, conditional branching, and how reaching
  definitions converge][Expl3-Linter-14] from `README.md`. (#240)

 [Expl3-Linter-13]: https://witiko.github.io/Expl3-Linter-13/ "Static analysis of expl3 programs (13): Reaching definitions and expandability"
 [Expl3-Linter-14]: https://witiko.github.io/Expl3-Linter-14/ "Static analysis of expl3 programs (14): Return values, conditional branching, and how reaching definitions converge"

#### Dependencies

This version of explcheck has made the following changes to third-party Git
submodules and other dependencies:

- Update the `latex3` submodule from 2026-09-09 to 2026-11-26. (b7ae156, d452c6b)
- Update the `latex3` submodule from 2026-11-26 to 2026-12-08. (be527b0)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- Always run all checks in scheduled CI runs. (f4f215f, 47de01f)
- Run all code checks after the third-party submodules have been updated. (b7ae156)
- Run all checks after the workflow file has been updated. (4b0edbc)
- Run third-party submodule check after the submodules have been updated. (47de01f)
- Bump `anthropics/claude-code-action`, used in `automatic-review.yml`, to 1.0.298.
  (contributed by @dependabot in #242)
- Work around anthropics/claude-code#103854, allowing promotional credits to be
  used in `automatic-review.yml`. (6dbe8cc)

## expltools 2026-11-23

### explcheck v0.25.0

#### New features

This version of explcheck has implemented the following new features:

- Add more support for flow analysis. (#215, #236, #239)

  This adds support for the following issues from the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. E508 (Unexpandable or restricted-expandable boolean expression)
  2. W512 (Defined an unexpandable function as unprotected)

#### Fixes

This version of explcheck has fixed the following problems:

- Report issues E420 (Locally setting a global variable) and E421 (Globally
  setting a local variable) in top-level code. (reported by @jasperhabicht and
  @cfr42 in #232, fixed in #235)

  Previously, these issues were not reported in top-level code, since the
  semantics of local and global assignments are equivalent there. However,
  since l3debug explicitly rejects inconsistent local/global assignments in
  top-level code, explcheck should do the same.

- Consider standalone boolean variables and constants such as `\c_true_bool`
  expandable within boolean expressions. (#236)

  Previously, these caused enclosing segments and functions to be considered
  unexpandable for issues E428 (Unexpandable or restricted-expandable boolean
  expression) and W429 (Defined an unexpandable function as unprotected). While
  correct for top-level material, this was incorrect for boolean expressions.
  Expandability is now estimated separately for different expansion contexts,
  and the issues use the appropriate estimates.

#### Architecture

This version of explcheck has made the following architectural changes:

- Add the module `explcheck-expandability.lua` for tracking expandability
  estimates. (#236)

- Add `outputs` to processing steps, remove `cleanup()` substeps. (#237..#239)

  Previously, transient results for passing data around processing substeps
  within a step were removed within `cleanup()` substeps. After this change,
  steps declare persistent results within `outputs` and all other transient
  results are automatically removed in the method `process_files()` from
  `explcheck-utils.lua`. This prevents unintended memory leaks between steps.

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Make documentation PDF/UA-2-compliant. (#233, #234)

  This makes the documentation use `\DocumentMetadata` to produce
  PDF/UA-2-compilant output. For gray issues from the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors], we
  add an explicit textual description "Not yet implemented" next to the section
  headings.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- Check the PDF/UA-2 compliance of the documentation with VeraPDF. (#233, #234)
- Skip steps in non-scheduled CI runs unless relevant code has changed. (#234,
  67c70c9)
- Only check third-party submodules in scheduled CI runs. (#235)

## expltools 2026-11-16

### explcheck v0.24.1

#### Fixes

This version of explcheck has fixed the following problems:

- Cache dynamically produced LPEG parsers. (#230)

  Previously, many LPEG parsers parameterized by configuration options were
  repeatedly constructed during analysis, unnecessarily consuming memory and
  CPU time. Most of these parsers are now cached by their corresponding
  parameters, so they are constructed only once per configuration.

- In expandability estimation, do not treat control sequences in unrecognized
  token sequences (`OTHER_TOKENS`) as definite function calls. (#230)

  Such control sequences may be used as data rather than expanded, potentially
  causing false-positive W429 (Defined an unexpandable function as unprotected)
  detections.

- Improve the time complexity of expandability estimation in semantic analysis.
  (discussed in #215, fixed in #230)

  Previously, the algorithm had worst-case time complexity O(D³), where D is
  the number of function definitions. The new algorithm uses a worklist to
  propagate expandability estimates through a dependency graph, reducing the
  complexity to O(D² + DC), where C is the number of definite function calls.

  The algorithm can now also be reused by flow analysis to weaken the
  expandability estimates produced by semantic analysis once #215 is resolved.

- Explain issues E428 and W429 with chains of control sequences. (#230)

  When reporting issues E428 (Unexpandable or restricted-expandable boolean
  expression) and W429 (Defined an unexpandable function as unprotected),
  a representative chain of control sequences responsible for the expandability
  estimate is now included as the issue context.

  The chain traces dependencies through user-defined functions, function
  variants, and indirect function definitions to the underlying cause, where
  known. For example, `\pgfgo_profile_use_goban:n -> \pgfgo_set:e ->
  \pgfgo_set:n -> \keys_set:nn` is now the context for a W429 issue reported
  in the file `pgf-go-profiles.sty` in TeX Live 2025.

  Note that there may be multiple causes for the expandability estimate.
  In that case, the context traces only one of them.

- Avoid unnecessary truncation of issue contexts in non-porcelain command-line
  output. (#230)

  Previously, issue contexts were truncated if they fit within the maximum
  width but would exceed it with an appended ellipsis.

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Bump GitHub Actions in `README.md`. (01ec993)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- Print code coverage report also separately for package files outside the
  `/doc` tree, in addition to all package and documentation files.
  (8fb7908, 08f14df)
- As a part of the code coverage report, print the number of files, groupings,
  and the percentage of expl3 bytes in all bytes. (b70b29b, 08f14df)
- Add a new workflow file `.github/workflows/automatic-review.yml` for
  automatic code review when a PR is marked as _Ready for review_. (sponsored
  by @koppor, f9b9d33, 6b0762e, 5ca64ff, 898136e, b3221c5)

## expltools 2026-09-24

### explcheck v0.24.0

#### Fixes

This version of explcheck has fixed the following problems:

- Ignore LaTeX3 standard-library commands newer than the value specified by the
  Lua option `latex3_definitions_max_added_date`. (#231)

  Since explcheck v0.20.0 from 2026-05-03, the option had no effect due to a
  typo.

#### New features

This version of explcheck has implemented the following new features:

- Export the version date of the LaTeX3 data files as `expl3_version` in the
  `explcheck-latex3.lua` module. (#219, #231)

- Include the dates when function and variable definitions were last updated in
  `definitions` from `explcheck-latex3.lua`. (#219, #231)

  This has increased the file size from circa 187K to circa 233K (+25%).

- Include lone macro definitions with no corresponding function or variable
  definitions in `explcheck-latex3.lua`. (#219, #231)

  Previously, `\begin{macro}` definitions in `l3*.dtx` files were disregarded
  unless the same control sequence also had corresponding `\begin{function}` or
  `\begin{variable}` definitions.

  After this change, macros without corresponding `\begin{function}` or
  `\begin{variable}` definitions are classified as functions or variables based
  on their names. This has increased the number of function definitions in
  `explcheck-latex3.lua` from 4,883 to 5,637 (+15%) and the number of variable
  definitions from 340 to 371 (+9%).

  This has further increased the file size from circa 233K to circa 247K (+6%).

  Overall, the size of `explcheck-latex3.lua` has increased from circa 187K to
  circa 247K (+32%) in this version of explcheck.

- In the command-line `--verbose` output, display the declared and estimated
  version of LaTeX3 required by the package files. (suggested by @dcpurton in
  #219, added in #231)

  For example, here is the output of running explcheck with the `--verbose`
  option on the files `markdown.tex` and `markdown.sty` from version 3.16.0 of
  the Markdown package for TeX from TeX Live 2026:

  ```
  Checking 2 files

  Checking /usr/local/texlive/2026/texmf-dist/tex/generic/markdown/markdown.tex OK

      [...]

      Preprocessing results:
      - Doesn't seem like a LaTeX style file
      - Declares no required LaTeX3 version

      [...]

      Required LaTeX3 version estimates:
      - Latest added LaTeX3 command: \tl_if_regex_match:nNTF (2024-12-08)
      - Latest updated LaTeX3 command: \sys_if_engine_luatex:TF (2026-07-20)
      - Earliest deprecated LaTeX3 command: \regex_match:Nn (2025-05-14)

      [...]

  [...]

  Checking /usr/local/texlive/2026/texmf-dist/tex/latex/markdown/markdown.sty   OK

      [...]

      Preprocessing results:
      - Seems like a LaTeX style file
      - Declares no required LaTeX3 version

      [...]

      Required LaTeX3 version estimates:
      - Latest added LaTeX3 command: \msg_info:nnnn (2021-05-18)
      - Latest updated LaTeX3 command: \cs_gset_protected:Npn (2023-09-27)

      [...]

  [...]

  Aggregate statistics:

  [...]

  - Required LaTeX3 version: undeclared, estimated at 2024-12-08 or later

  [...]
  ```

  This allows package authors to determine how recent a version of `l3kernel`
  their code requires.

  Note that some obfuscated LaTeX3 commands may be missed by the analysis and
  that only the latest added date, not the latest updated date, is considered
  in the final recommendation in the "Aggregate statistics" section. The
  reported version should therefore be treated as a lower-bound estimate that
  requires human verification.

- Report a warning when a standard-library LaTeX3 command is too recent.
  (discussed with @dcpurton in #219, added in #231)

  This adds two new warnings W210 and W306, titled "LaTeX3 command too recent",
  to sections 2 and 3 of the document titled [_Warnings and errors for the
  expl3 analysis tool_][warnings-and-errors] and implements them. These
  warnings are raised when a package file uses standard-library LaTeX3 commands
  introduced after the date specified by the Lua option
  `latex3_definitions_max_added_date`.

  A possible workflow is to run `explcheck --verbose` on your package and pin
  the reported required LaTeX3 version (e.g., `2024-12-08` in the example
  above) using `\NeedsTeXFormat{LaTeX2e}[2024-12-08]` and/or
  `\RequirePackage{expl3}[2024-12-08]`. Alternatively or additionally, set the
  Lua option `latex3_definitions_max_added_date` to `"2024-12-08"` in your
  `.explcheckrc` config file. If you later use newer LaTeX3 commands, these
  warnings will prompt you to either raise the required version or replace
  those commands.

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- In the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors],
  grey out labelled work-in-progress issues. (reported by @muzimuzhi in #227,
  fixed in #228)

  Previously, labelled issues were assumed to be finished, whereas issues with
  automatically generated identifiers were assumed to be work-in-progress.
  However, some recent issues, like W512 (Defined an unexpandable function as
  unprotected), are labelled, since other issues already refer to them, but
  they are still marked as a work in progress. After this change, these issues
  are no longer considered finished and are properly designated as unfinished
  in the documentation.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- Check if the `latex3` submodule points to the latest stable release.
  (reported by @muzimuzhi in #226, fixed in #229)

  Previously, the CI would nudge us to update the `latex3` submodule
  to the latest development version of LaTeX3, which would cause the file
  `explcheck-latex3.lua` to include bleeding-edge information from the
  LaTeX3 files `l3obsolete.txt`, `l3prefixes.csv`, and `l3*.dtx`.

  However, as mentioned by @muzimuzhi in #226, "in most cases, packages
  are written to work with stable [...] releases". This preference was
  corroborated by @u-fischer in the same ticket. Therefore, after this change,
  the CI will nudge us towards the latest stable rather than development
  releases.

- Check if the `latex3` submodule points exactly to a Git tag. (#229)

#### Dependencies

This version of explcheck has made the following changes to third-party Git
submodules and other dependencies:

- Update the `latex3` submodule from 2026-09-09-dev to 2026-09-09 and continue
  pinning stable rather than development releases. (reported by @muzimuzhi in
  #226, fixed in #229)

## expltools 2026-09-16

### explcheck v0.23.2

#### Fixes

This version of explcheck has fixed the following problems:

- Prevent TeX primitives like `\def` and `\let` from producing false positive
  detections of issue W507 (Setting a function before definition).
  (reported by @muzimuzhi in #221, fixed in #225)

## expltools 2026-09-15

### explcheck v0.23.1

#### Fixes

This version of explcheck has fixed the following problems:

- Do not report issue W429 (Defined an unexpandable function as unprotected)
  for indirect function definitions or function variants derived from fully or
  restricted-expandable functions.
  (reported by @u-fischer and @muzimuzhi in #223, fixed in #224)

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Link [blog post about TUG 2026][Expl3-Linter-12] from `README.md`. (0dd48cb)

 [Expl3-Linter-12]: https://witiko.github.io/Expl3-Linter-12/ "Static analysis of expl3 programs (12): Expltools goes to Canada"

#### Dependencies

This version of explcheck has made the following changes to third-party Git
submodules and other dependencies:

- Update the `latex3` submodule from 2026-06-19-dev to 2026-09-09-dev.
  (4731ae7, 8cfa5cc, 7e544b0)

## expltools 2026-06-25

### explcheck v0.23.0

#### Dependencies

This version of explcheck has made the following changes to third-party Git
submodules and other dependencies:

- Update the `latex3` submodule from 2026-05-15-dev to 2026-06-19-dev.
  (61b5ce2, 25d108d)
- Bump `actions/checkout` from 6 to 7. (contributed by @dependabot in #222)

## expltools 2026-05-29

### explcheck v0.22.0

#### New features

This version of explcheck has implemented the following new features:

- Add more support for flow analysis. (#218)

  This adds support for the following issues from the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. W517 (Unused variable or constant)

- In the semantic analysis, add a call type for standalone variable or constant
  control sequences. (#213, #215)

  Previously, standalone variable or constant control sequences were considered
  other unrecognized tokens. This has improved [code coverage][] by 33,294
  expl3 tokens (~0.4% of all expl3 tokens) on TeX Live 2025.

- Perform semantic analysis on boolean expression segments. (#213, #215)

- Detect boolean expression segments in calls to control sequences like
  `\bool_if:nTF`. (#215, #217)

- Emit both `VARIABLE_DECLARATION` and `VARIABLE_DEFINITION` statements for
  constant definitions like `\tl_const:Nn`. (#218)

  Previously, only a `VARIABLE_DEFINITION` statement would have been produced,
  requiring special-casing for issues like W415 (Unused variable or constant),
  W416 (Setting an undeclared variable), and W419 (Using an undeclared variable
  or constant).

- In flow analysis, draw `VARIABLE_USE` and `VARIABLE_USE_RETURN` edges. (#218)

- Include the number of reaching definition loops in verbose command-line
  output. (#218)

#### Fixes

This version of explcheck has fixed the following problems:

- Do not report issue W415 (Unused variable or constant) for defined box
  variables. (reported by @dcpurton in #214, fixed in #216)

  Defining box variables can have useful side effects even if the variable
  isn't used elsewhere.

- In the semantic analysis, consider `\⟨type⟩_log:*` a variable use. (#217)

- Reduce false positive detections of issues E408 (Calling an undefined
  function), E411 (Indirect function definition from an undefined function),
  and W416 (Setting an undeclared variable). (#218)

  This was achieved by using pattern-based matching for only partially
  understood variable declarations and function definitions.

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Remove planned issue W511 (Defined an expandable function as protected), since
  it doesn't actually constitute an issue: there are good reasons to protect a
  function from expansion, even if it is otherwise expandable. (#213)

#### Housekeeping

This version of explcheck has completed the following housekeeping tasks:

- Reduce repetition in the function `analyze_group_wide_statements()` from
  `explcheck-semantic-analysis.lua` by introducing two new mechanisms:
  maybe-trackers and statement category lists and indices. (#217)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- In the CI, force flow analysis for TeX Live 2025 rather than the latest TeX
  Live, so that we can compare the diff against our 2025 baselines. (ea03ec0)
- In the CI, check that the `lua-toml` submodule is up-to-date even if checking
  the `latex3` submodule failed. (340f6bc)

#### Dependencies

This version of explcheck has made the following changes to third-party Git
submodules and other dependencies:

- Update the `latex3` submodule from 2026-04-28-dev to 2026-05-15-dev. (85b126a)

## expltools 2026-05-12

### explcheck v0.21.0

#### New features

This version of explcheck has implemented the following new features:

- Add command-line option `--inline-config`. (suggested by @muzimuzhi in #203,
  added in #211)

  This option accepts a TOML string that is treated as a config file,
  overriding any options specified in config files. The option may be specified
  repeatedly; when the same Lua option appears in multiple TOML strings, later
  occurrences take precedence.

  With this option, you can set ad-hoc Lua options without creating a config
  file. For example, to disable the Lua option `stop_early_when_confused`, you
  can write `--inline-config defaults.stop_early_when_confused=false`.

- Support specifying Lua options at the top level of the config file.
  (suggested by @muzimuzhi in #203, added in #211)

  This allows you to omit the `[defaults]` section from your config file. For
  example, the following is now a complete valid config file:

  ``` toml
  max_line_length = 120
  ignored_issues = ["w100", "S"]
  ```

  This also simplifies the use of the `--inline-config` command-line option:
  you can now write `--inline-config stop_early_when_confused=false` without
  the previously required `defaults.` prefix.

- Change the semantics of the Lua options
  `max_reaching_definition_inner_loops` and
  `max_reaching_definition_outer_loops` to perform a partial reaching
  definition analysis when the limits are exceeded. (#212, 975f91d)

  Previously, exceeding either limit would cause explcheck to abort the
  analysis. Now, processing only aborts when the number of reaching definition
  loops exceeds the theoretical upper bounds, which indicates a bug. By
  contrast, when the limits specified by these options are exceeded, explcheck
  now continues with a partial analysis. This may lead to false positive issues
  reported by the flow analysis, but can also greatly improve performance.

#### Fixes

This version of explcheck has fixed the following problems:

- Do not report issue W429 (Defined an unexpandable function as unprotected)
  for restricted-expandable functions. (e507747)

- Fix potentially untrue assertion predicates in the flow analysis. (reported
  by @muzimuzhi in #208, fixed in #209)

- Do not expect the `statements` key in all segments. (#212)

  Some segment types such as `BOOLEAN_EXPRESSION` only contain `calls`, not
  `statements`.

#### Deprecations

This version of explcheck has deprecated the following features and scheduled
them for removal in v1.0.0:

- Rename the Lua option `config_file` to `config_files` and deprecate
  `config_file`. (#211)

- Deprecate the command-line option `--expl3-detection-strategy`. (#211)

  If you rely on this option, you may set it using `--inline-config`. For
  example, you would replace `--expl3-detection-strategy always` with
  `--inline-config 'expl3_detection_strategy = "always"'`.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration (CI):

- Run the flow analysis on the whole TeX Live in the CI. (#208, #210, #212,
  975f91d, 59be8c3)
- Cancel previous CI run from the same branch or pull request. (cae310d)
- Do not run the CI when tags are pushed. (d88b2f1, 8c7a960)

## expltools 2026-05-03

### explcheck v0.20.0

#### New features

This version of explcheck has implemented the following new features:

- Add more support for flow analysis. (#188)

  This adds support for the following issues from the document titled
  [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. E428 (Unexpandable or restricted-expandable boolean expression)
  2. W429 (Defined an unexpandable function as unprotected)
  3. W502 (Unused private function)
  4. W503 (Unused private function variant)

  Out of these issues, warning W429 is particularly pervasive, being reported
  for 573 package files in TeX Live 2025.

- In `explcheck-latex3.lua`, add `definitions["function"]` and
  `definitions.variable` properties with LPEG parsers that accept LaTeX3
  standard-library function and variable names, respectively, and capture their
  properties, such as expandability and the date when they were added or most
  recently updated. (#201, co-authored by @josephwright in latex3/latex3#1885
  and latex3/latex3#1886)

  For example, `lpeg.match(definitions["function"], "msg_expandable_error:nn")`,
  where `definitions = require("explcheck-latex3").definitions`, returns
  the Lua table `{ EXP = "full", added = "2015-08-06" }`.

  These parsers are generated by `generate-explcheck-latex3.lua` from a new
  third-party submodule at `third-party/latex3`, which points to a reasonably
  recent version of the LaTeX3 development repository. At commit
  latex3/latex3@ff6927ae8, the parsers recognize 4,850 LaTeX3 standard-library
  functions and 339 variables.

- Support multiple user config files being specified in the command-line option
  `--config-file` and the corresponding Lua option `config_file`. (discussed
  with @muzimuzhi in #203, added in #201)

- Add Lua option `defined_csnames` that specifies which control sequences
  should always be assumed to be defined. (discussed with @muzimuzhi and
  @alceu-frigeri in #206, added in #201)

  This option provides a more fine-grained alternative to the earlier
  `imported_prefixes`. For example, suppose the control sequences
  `\module_foo:` and `\module_bar:` are imported and should always be
  considered defined. A coarse-grained way to express this is:

  ``` toml
  [defaults]
  imported_prefixes = ["module"]
  ```

  However, this also suppresses warnings and errors for all control sequence
  names matching `\module_*`, as well as message names matching `module/*`,
  which may be undesirable. Using `defined_csnames`, the same intent can be
  expressed more precisely:

  ``` toml
  [defaults]
  defined_csnames = ["module_foo:", "module_bar:"]
  ```

  This way, only warnings and errors related to the listed control sequence
  names are suppressed.

- Add Lua option `latex3_definitions_max_added_date`, which limits how recent
  LaTeX3 standard-library function and variable definitions are considered
  during analysis. (#201)

  This affects issues E428 and E508 (Unexpandable or restricted-expandable
  boolean expression) and W429 and W512 (Defined an unexpandable function as
  unprotected), as well as any issues that are only reported for user-defined
  functions and variables, not for LaTeX3 standard-library ones.

  For example, your config file `.explcheckrc` might look as follows if you
  want to only consider deprecations, prefixes, and definitions from
  TeX Live 2025 and earlier:

  ``` toml
  [defaults]
  l3obsolete_max_deprecated_date = "2025-09-29"
  l3prefixes_max_first_registered_date = "2025-12-02"
  latex3_definitions_max_added_date = "2025-07-08"
  ```

  These dates can be obtained by running `generate-explcheck-latex3.lua` with
  the Git submodule `third-party/latex3` checked out at a commit corresponding
  to TeX Live 2025. One reasonable approximation is the Git tag `2026-01-19`,
  since `/usr/local/texlive/2025/texmf-dist/tex/latex/l3kernel/expl3-code.tex`
  in the Docker image `texlive/texlive:TL2025-historic` contains
  `\def\ExplFileDate{2026-01-19}`. The script then produces output such as:

  ```
  LPEG parsers and other information extracted from LaTeX3 data files.
  Generated on 2026-04-30 from the following files:
  - "l3obsolete.txt" with the latest obsolete entry from 2025-09-29: `\l_keys_choice_tl`
  - "l3prefixes.csv" with the latest registered prefix from 2025-12-02: "asmejour"
  - 85 "l3*.dtx" files with 4,753 function and 340 variable definitions:
    - Latest added function or variable from 2025-07-08: `\tl_retokenize:n`
    - Latest updated function or variable from 2025-09-29: `\l_keys_choice_int`
  ```

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Remove planned issues E509 (Expanding an unexpandable function) and E510
  (Fully-expanding a restricted-expandable function), since none of these
  constitute an error: the functions simply remain unexpanded. (#201)

- Plan for weaker versions of the issues E508 (Unexpandable or
  restricted-expandable boolean expression) and W512 (Defined an unexpandable
  function as unprotected) in semantic analysis under the identifiers E428 and
  W429, respectively, and the same names. (#201)

- Plan for further analysis of integer expressions in Section "Caveats". (#201)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Bump `softprops/action-gh-release` from 2 to 3. (contributed by @dependabot
  in #199)

- Check that third-party submodules are up-to-date. (#201)

## expltools 2026-04-13

### explcheck v0.19.2

#### Fixes

This version of explcheck has fixed the following problems:

- Recognize `\prop_new_linked:N` as a variable declaration statement
  and `\prop_const_from_keyval:Nn`, `\prop_const_linked_from_keyval:Nn`,
  `\prop_set_from_keyval:Nn`, and `\prop_gset_from_keyval:Nn` as
  constant and variable definition statements. (reported by @muzimuzhi in #196,
  fixed in #198)

  More generally, this change also adds support for constant definitions in the
  form `\⟨type⟩_const_from_⟨base_type⟩:*`. This improves [code coverage][] by
  37,759 expl3 tokens (~0.4% of all expl3 tokens) on TeX Live 2026.

- Correctly differentiate between direct and indirect variable and constant
  definitions in the form `\⟨type⟩_(set|gset|const)_from_⟨base_type⟩:*`. (#198)

- Only report issues E504 (Function variant for an undefined function),
  E506 (Indirect function definition from an undefined function), and
  W507 (Setting a function before definition) for top-level reachable segments.
  (reported by @muzimuzhi in #195, fixed in #198)

- Do not report issue E505 (Calling an undefined function) for indirect
  definitions that resolve to well-known control sequence names.
  (reported by @muzimuzhi in #197, fixed in #198)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Update the `zauguin/install-texlive` action to v4.3. (484989a)
- Retry `tlmgr install` and `update`. (#198)

## expltools 2026-04-07

### explcheck v0.19.1

#### Fixes

This version of explcheck has fixed the following problems:

- Fix malformed context for issue E505 (Calling an undefined function).
  (reported by @muzimuzhi in #191, fixed in #193)

- Do not capture a newline after expl3-like material. (#193)

  This excludes the newline from the context messages and byte ranges for
  issues like E102 (Expl3 material in non-expl3 parts).

- Only put argument specifiers in the context of issue E201 (Unknown argument
  specifiers), not the whole control sequence name. (#193)

  This makes the context of issue E201 consistent with issue E427 (Comparison
  conditional without signature `:nnTF`).

- Fix the context of issue W200 ("Do not use" argument specifiers) missing
  characters when the name of the control sequence ends with double-superscript
  characters, like `\tex_let:^^44`. (#193)

- Report resolved control sequence names (like `\tex_let:D`) instead of the raw
  input text (like `\tex_let:^^44`) for issues W200 and W202 (Deprecated
  control sequences). (#193)

- Fix an incorrect assertion in code that reports issues E500 (Multiply defined
  function) and W501 (Multiply defined function variant). (reported by
  @muzimuzhi in #192, fixed in #194)

- Do not consider a definition being reached by itself a redefinition.
  (reported by @muzimuzhi in #192, fixed in #194)

  This prevents false positive detections of the issues E500 and W501.

- Do not report issue E505 (Calling an undefined function) when calling empty
  functions. (reported by @muzimuzhi in #192, fixed in #194)

- Weaken the confidence of incoming reaching definitions when the in-degree is
  greater than one. (reported by @muzimuzhi in #192, fixed in #194)

- Do not report issues for uninteresting macro-statements that are skipped
  during flow analysis and therefore have incomplete or unreliable information
  recorded. (#194)

- Only require definite reaching definitions for issues E500 and W501, not
  issues E504 (Function variant for an undefined function), E506 (Indirect
  function definition from an undefined function), and W507 (Setting a function
  before definition). (#194)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Check issue context in tests. (reported by @muzimuzhi in #191, added in #193)

## expltools 2026-03-30

### explcheck v0.19.0

#### New features

This version of explcheck has implemented the following new features:

- Add more support for flow analysis. (#188)

  This adds support for the following issues from Section 5.1 of the document
  titled [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

   1. E500 (Multiply defined function)
   2. W501 (Multiply defined function variant)
   3. E504 (Function variant for an undefined function)
   4. E506 (Indirect function definition from an undefined function)
   5. W507 (Setting a function before definition)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Update regression baselines from TeX Live 2024 to 2025. (f57c0080..e0ce50c4)
- Test TeX Live 2026. (c578802e)
- Disable caching in the `zauguin/install-texlive` action.
  (added by @zauguin in zauguin/install-texlive#128 and 611fde4)

## expltools 2026-03-13

### explcheck v0.18.2

#### Fixes

This version of explcheck has fixed the following problems:

- Support `c`-type arguments in variable and constants declarations,
  definitions, and uses. (#187)

  This improved [code coverage][] from ca 21% to 25% of all expl3 tokens on
  TeX Live 2024.

- Do a better job detecting arguments in unrecognized replacement texts when
  extracting control sequence name patterns from `c`-type arguments in function
  calls. (#187)

- In semantic analysis, consider the base variables in indirect variable
  definitions to be used, similarly to how base functions in indirect
  function definitions are considered used. (#187)

  This has removed a dozen false positive detections of issue W415 (Unused
  variable or constant) on TeX Live 2024.

- Include `\q_no_value` among well-known expl3 control sequence names. (#187)

- Have the issue E417 (Setting a variable as a constant) mask the issue E421
  (Globally setting a local variable). (#187)

  This has removed a couple questionable detections of the issue E421 on
  TeX Live 2024.

- Only consider potentially used function (variant) (un)definitions in the flow
  analysis. (suggested by @lostenderman in #156, fixed in #187)

  This change improves processing time by about 3% for an average package file
  in TeX Live 2024, and by up to 91% (or 11×) for large files such as
  `expl3-code.tex` when flow analysis is enabled despite incomplete code
  understanding. It also reduces the memory footprint of flow analysis by
  up to 4× for those files.

  After this change, the default value of the Lua option
  `max_reaching_definition_inner_loops` has been reduced from 650,000
  to just 350,000 inner-loop iterations.

Overall, the changes in the past two releases have reduced the processing time
for large files such as `expl3-code.tex` from months to a little over an hour
(up to 800×) when flow analysis is enabled despite incomplete code
understanding, and have reduced the memory footprint of flow analysis by up to
12× for those files.

## expltools 2026-03-10

### explcheck v0.18.1

#### Fixes

This version of explcheck has fixed the following problems:

- Merge consecutive blocks of function (variant) definitions and function
  undefinitions into macro-statements that form flow-graph vertices instead
  of individual statements. (suggested by @lostenderman in #156, fixed in #183)

  This change improves processing time by about 10% for an average package file
  in TeX Live 2024, and by up to 98% (or 53×) for large files such as
  `expl3-code.tex` when flow analysis is enabled despite incomplete code
  understanding. It also reduces the memory footprint of flow analysis by
  up to 3× for those files.

  After this change, the default value of the Lua option
  `max_reaching_definition_inner_loops` has been reduced from 30,000,000
  to just 650,000 inner-loop iterations.

- Fix the assignment of segment numbers to replacement texts. (#183)

  This would cause function definition statements to point to segments other
  than the replacement texts, confusing the flow analysis.

  This change reduces processing time by about 2% for an average package file
  in TeX Live 2024, and by up to 11% for large files such as `expl3-code.tex`
  when flow analysis is enabled despite incomplete code understanding.

- Raise an error on ambiguous uses of `--long-option VALUE`, where `VALUE` is
  a valid command-line option. (contributed by @muzimuzhi in #185 and c48fa116)

#### Docker image

This version of explcheck has made the following changes to our Docker image
`ghcr.io/witiko/expltools/explcheck`:

- Replace Lua 5.3 with LuaJIT in `Dockerfile`. (#184)

  This change improves processing time by about 33% for an average package
  file in TeX Live 2024, and by up to 61% for large files such as
  `expl3-code.tex` when flow analysis is enabled despite incomplete code
  understanding.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Run regression tests on different Lua interpreters: Lua 5.2, 5.3, 5.4,
  LuaTeX, and LuaJIT. (#184)
- Bump `docker/login-action` from 3 to 4. (contributed by @dependabot in #186)

Overall, the changes in this release reduce the processing time for large
files such as `expl3-code.tex` from months to hours (up to 65×) when flow
analysis is enabled despite incomplete code understanding, and reduce the
memory footprint of flow analysis by up to 3× for those files.

While this is still insufficient for real-time use (e.g., in a language server;
see ticket #68), it makes the tool practical for scenarios such as continuous
integration.

For a discussion of other potential performance improvements of the flow
analysis, see ticket #156.

## expltools 2026-03-04

### explcheck v0.18.0

#### New features

This version of explcheck has implemented the following new features:

- In human-readable output, mention that further issues may be reported after
  fixing the current errors after we have failed fast. (reported by @dbitouze
  and @muzimuzhi in #170 and #171, fixed in #175)

- Add more support for flow analysis. (#176)

  This adds support for the following issues from Section 5.1 of the document
  titled [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

   1. E505 (Calling an undefined function)

  Flow analysis is now enabled by default for all package files with at least 95%
  code understanding.

- Support separate command-line options `--long-option value` in addition to
  `--long-option=value`. (contributed by @muzimuzhi in #178)

- Deprecate the command-line options `--group-files={true|false|auto}` and
  `--make-at-letter={true|false|auto}`. Add the valueless options
  `--make-at-letter`, `--make-at-other`, `--group-files`, and
  `--no-group-files`. (#178)

  The expected usage is now as follows:

  - `--make-at-letter` instead of `--make-at-letter=true`
  - `--make-at-other` instead of `--make-at-letter=false`
  - `--group-files` instead of `--group-files=true`
  - `--no-group-files` instead of `--group-files=false`
  - no option instead of `--make-at-letter=auto` and `--group-files=auto` (default)

  The deprecated options are scheduled for removal in version 1.0.0.

#### Code understanding

This version of explcheck introduces the following changes to code understanding
and to how it evaluates its own level of confidence:

- Add support for `\cs_undefine:N`. (#176)
- Treat simple constant and variable definitions, as well as message texts, as
  well-understood. (#176)
- Consider `FUNCTION_CALL` statements high-confidence and well-understood only
  if there are no potential low-confidence definitions of the called function.
  (#176)
- Support the plain TeX `\newtoks` command and the corresponding deprecated
  expl3 function `\toks_new:N`. (#176)

These changes have had a mixed effect on the [code coverage][]. Overall, it has
remained mostly stable, but coverage on the current TeX Live 2025 snapshot
(2026-02-19) now rounds to 19%, down from the previous 20%.

 [code coverage]: https://witiko.github.io/Expl3-Linter-11/#code-coverage

#### Fixes

This version of explcheck has fixed the following bugs:

- Fix an integer overflow in function `format_pathname()`. (reported by
  @muzimuzhi in #163, fixed in 776eb72)
- Fix a failure to load TOML files whose last line is a comment without
  a trailing newline. (reported by @Chipsterjulien in jonstoler/lua-toml#27
  and by @muzimuzhi in #165, fixed in #166)
- Record control sequence name usage and definitions in unanalyzed arguments.
  (reported by @dbitouze in #170 and #173, fixed in #174)
- Do not produce warning S204 (Missing stylistic whitespaces) for repeated
  begin group (`{{`) or end group (`}}`). (discovered in witiko/markdown#623,
  fixed in #177)
- In issue W419 (Using an undeclared variable or constant), also report
  undeclared usages through `V`- and `v`-type arguments. (#176)

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Document that `% noqa` at the top of a file silences issues everywhere.
  (f1528f1)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Run LuaLS even if Luacheck failed. (95f71a1)
- Run one additional process to reduce the problem of idle CPUs near the end
  while one worker grinds a difficult task. (#174, 19ceb45)
- Increase the time limit for running explcheck over the entire TeX Live
  from 3 to 5 minutes. (#176)
- Migrate from `TeX-Live/setup-texlive-action@v3` to `zauguin/install-texlive@v4`.
  (drafted by @koppor in koppor#1 and independently suggested by @muzimuzhi and
  @gucci-on-fleek in #178, added in #181)
- Bump `actions/upload-artifact` from 6 to 7. (contributed by @dependabot in #179)
- Bump `actions/download-artifact` from 7 to 8. (contributed by @dependabot in #180)

## expltools 2026-02-05

### explcheck v0.17.1

#### Fixes

This version of explcheck has fixed the following bugs:

- Speed up processing steps before flow analysis. (#158..#161, aadd378)

  These changes improve processing time by about 15% for an average package
  file in the current TeX Live, and by up to 300% for large files like
  `expl3-code.tex`.

#### Documentation

This version of explcheck has made the following improvements to the documentation:

- Specify syntax highlighting for configuration files. (contributed by
  @muzimuzhi in #157)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Check Lua code using [the Lua Language Server (LuaLS)][LuaLS] in addition to
  [Luacheck][]. (#161)

 [LuaLS]: https://github.com/LuaLS/lua-language-server
 [Luacheck]: https://github.com/mpeterv/luacheck

- Add a 3-minute time limit when running explcheck over the entire TeX Live
  to prevent excessively long analyses or infinite loops. (#161)

## expltools 2026-01-27

### explcheck v0.17.0

#### Development

This version of explcheck has implemented the following new features:

- Implement reaching definitions algorithm for function (variant) definitions
  to the flow analysis. (#152)

  This algorithm has been described in some detail in [a recent blog
  post][Expl3-Linter-11.5].

   [Expl3-Linter-11.5]: https://witiko.github.io/Expl3-Linter-11.5/ "Static analysis of expl3 programs (11½): Chunks, edges, flow graphs, confidence, and reaching definitions"

  Flow analysis remains disabled by default, since no issues are reported from
  it yet. To enable it, set the Lua option `stop_after = "flow analysis"`
  either in your Lua code or your configuration file.

  After this change, you may already see preliminary flow analysis results in
  explcheck's verbose output. However, unless explcheck understands your file
  sufficiently well, it will typically stop before reaching the flow analysis
  step and will report this in the verbose output.

  If explcheck reaches semantic analysis, you can encourage it to proceed to
  flow analysis by decreasing the Lua option `min_code_coverage` towards zero.
  If explcheck bails out earlier, try disabling `stop_early_when_confused` or,
  ideally, improve your code quality and contribute to expltools so that it can
  understand your code better. 😉

- In the syntactic analysis, fix the assignment of segment numbers to `T`- and
  `F`-type arguments. (#152)

- Add Lua options `max_reaching_definition_inner_loops` and
  `max_reaching_definition_outer_loops`. (#152)

  These options help guard against the reaching definitions algorithm failing
  to converge fast.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Bump actions/download-artifact from 6 to 7. (contributed by @dependabot in #153)

- Bump actions/upload-artifact from 5 to 6. (contributed by @dependabot in #154)

- Display processing progress in the CI. (#152)

- Analyze package files using multiple CPUs in the CI. (#152)

  This speeds up the CI by ca 40% from ca 25 minutes to ca 15 minutes.

## expltools 2025-11-24

### explcheck v0.16.0

#### Development

This version of explcheck has implemented the following new features:

- Support specifying cut-off dates for deprecations from the file
  `l3obsolete.txt` and prefixes from the file `l3prefixes.csv`.
  (suggested by @YDX-2147483647 in #147 and #149, added in #150)

  For example, here is how your config file `.explcheckrc` might look if you
  would like to only take into account the deprecations and prefixes from
  TeX Live 2024 and earlier:

  ``` toml
  [defaults]
  l3obsolete_max_deprecated_date = "2024-03-30"
  l3prefixes_max_first_registered_date = "2024-11-18"
  ```

  You may get these dates by running the script `generate-explcheck-latex3.lua`
  with files `l3obsolete.txt` and `l3prefixes.csv` from TeX Live 2024 placed in
  the current working directory or other locations indexed by the KPathSea
  library. Here is the output of the script:

  ```
  LPEG parsers and other information extracted from LaTeX3 data files.
  Generated on 2025-11-06 from the following files:
  - "l3obsolete.txt" with the latest obsolete entry from 2024-03-30
  - "l3prefixes.csv" with the latest registered prefix from 2024-11-18
  ```

  You may also just use the dates of the last update to TeX Live 2024
  (2025-03-09) for both options, see https://tug.org/historic, directory
  `systems/texlive/2024/tlnet-final`.

#### Fixes

This version of explcheck has fixed the following bugs:

- Fix an attempt to index a nil value in function `count_segments()` from the
  file `explcheck-evaluation.lua`. (#150)

  This bug would surface when printing results for files whose processing
  stopped before the syntactic analysis step.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Use historic files "l3obsolete.txt" and "l3prefixes.csv" in CI. (#150)

- Include example files from the `doc` subtree in regression tests. (#150)

  This has reduced code coverage from ca 24% to 21% of all expl3 tokens on
  TeX Live 2024 and from ca 22% to 20% on current TeX Live 2025 (2025-11-06).

- Check if the configuration is minimal even for expl3 files without any
  issues. (#150)

  This is necessary to prevent incorrect recommendations to remove unnecessary
  default settings from the file `.explcheckrc` in the script
  `prune-explcheck-config.lua`.

- Bump actions/checkout from 5 to 6. (contributed by @dependabot in #151)

## expltools 2025-10-22

### explcheck v0.15.0

#### Development

This version of explcheck has implemented the following new features:

- Add support for a non-standard Vim's quickfix errorformat item `%M` in the
  Lua option `error_format`. (discussed with @YDX-2147483647 in #143, added in
  #144)

  Compared to `%m`, `%M` contains not just the issue description (e.g. "unused
  private function") but also the optional issue context (e.g. "unused private
  function: `\__example_foo:n`"), just like the human-readable output ever since
  explcheck v0.12.0.

- Recognize calls to known or defined functions and function variants as a
  new statement type `FUNCTION_CALL` distinct from `OTHER_STATEMENT`. (#141)

  For the purpose of code coverage, calls to defined functions and function
  variants are now considered well-known tokens. This has significantly
  increased code coverage on TeX Live 2024 (from ca 13% to 30% of all expl3
  tokens).

- Only detect well-understood tokens in analyzed parts of statements. (#141)

  Specifically, this prevents us from considering e.g. the value in a variable
  definition well-understood, unless we have analyzed it. After this change,
  the code coverage should be a better lower-bound estimate of actual code
  understanding. This has significantly reduced code coverage on TeX Live 2024
  (from ca 30% to 24% of all expl3 tokens).

- Add context for the issue S103 (Line too long). (#141)

- Draft flow analysis. (#141)

- Include expl3 part delimiters in the total number of bytes. (#141)

  This increases the estimated number of expl3 bytes and allows us to determine
  whether two expl3 parts are immediately adjacent when we disregard
  delimiters, which has some significance for the flow analysis.

#### Fixes

This version of explcheck has fixed the following bugs:

- Fix the detection of the issue S103 (Line too long), which was previously
  often only detected in parts of the input files outside expl3 parts. (#141)

## expltools 2025-10-04

### explcheck v0.14.0

#### Fixes

This version of explcheck has fixed the following bugs:

- Do not produce a Lua error when trying to generate all compatible specifiers
  for base specifiers `T`, `F`, `p`, `w`, and `D`. (reported by @muzimuzhi in
  #137, fixed in #138)

- Fix the description of issue S413, which was previously "Malformed variable
  or constant" rather than "Malformed variable or constant _name_".
  (reported in #137 and #139, fixed in #140)

- Reduce the range of semantic analysis issues to the smallest possible code
  region. (reported by @muzimuzhi in #137 and #139, fixed in #140)

  This is to reduce the chance of `% noqa` comments within long statements
  inadvertently silencing issues related to other parts of the statement.
  Specifically, the ranges of the following issues were narrowed from entire
  statements to particular parts of those statements:

  1. **W401 (Unused private function) and E404 (Protected predicate function):**
     From the beginning of the function definition to the beginning of the
     function replacement text (exclusive), if any, or the whole function
     definition otherwise.

  2. **T403 (Function variant of incompatible type) and W410 (Function variant
     of deprecated type):** The argument with the list of variant specifiers.

  3. **E405 (Function variant for an undefined function):** The argument with
     the function name.

  4. **E408 (Calling an undefined function):** The undefined function name.

  5. **S412 (Malformed function name), S413 (Malformed variable or constant
     name), and S414 (Malformed quark or scan mark name):** The argument with
     the malformed name.

  6. **W415 (Unused variable or constant), W416 (Setting an undeclared
     variable), E417 (Setting a variable as a constant), E418 (Setting a
     constant), W419 (Using an undeclared variable or constant), E420 (Locally
     setting a global variable), and E421 (Globally setting a local
     variable):** The argument with the variable or constant name.

  7. **T422 (Using a variable of an incompatible type):** From the beginning
     of the variable/constant declaration/definition/use to the beginning of
     any arguments following the variable/constant names (exclusive).

  8. **W423 (Unused message):** From the beginning of the message definition
     to the beginning of the message text (exclusive).

  9. **E424 (Using an undefined message):** From the beginning of the message use
     to the first text argument (exclusive), if any, or the whole message use
     otherwise.

  10. **E425 (Incorrect parameter in message text):** The incorrect parameter token.

  11. **E427 (Comparison conditional without signature `:nnTF`):** The argument
      with the comparison conditional name.

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Fix the documentation of issue S413 (Malformed variable or constant name).
  (reported by @muzimuzhi in #137 and #139, fixed in #140)

  The module name is mandatory in the variable and constant name, as documented
  in Section 3.2 (Formal naming syntax) of the document titled [_The `expl3`
  package and LaTeX3 programming_][expl3].

 [expl3]: https://mirrors.ctan.org/macros/latex/required/l3kernel/expl3.pdf

- Change the description of issue E425 from "Incorrect parameters in message
  text" to "Incorrect parameter in message text". (#140)

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Generate the file `explcheck-latex3.lua` from the files `l3obsolete.txt` and
  `l3prefixes.csv` in the package `l3kernel-dev` rather than `l3kernel`. (#140)

## expltools 2025-09-29

### explcheck v0.13.0

#### Fixes

This version of explcheck has fixed the following bugs:

- Do not deduplicate issues with the same identifier and range but different
  context. (#132)

- Do not report issues E420 (Locally setting a global variable) and E421
  (Globally setting a local variable) in top-level code. (21e2023a, 61a40cb7,
  cfa7847b)

- Support message definitions using the deprecated function `\msg_gset:nn...`.
  (3101d9ff)

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Plan issue S105 (Needlessly ignored issue). (#130, #132)

#### Development

This version of explcheck has implemented the following new features:

- Support inter-file dependencies. (#129, #131)

  After this change, you may manually _group files_ from the command-line
  interface as follows:

        explcheck first.tex + second.tex , third.tex , fourth.tex

  The above command would cause the files `first.tex` and `second.tex` to be
  processed together and allow explcheck to assume that these files will always
  be used together. As a result, using e.g. a function in the file `first.tex`
  that is only defined in the file `second.tex` would no longer raise the error
  E408 (Calling an undefined function).

  To control how files are grouped by default, you may use the new command-line
  option `--group-files`. To process a group of files in Lua, you may use the
  function `process_files()` from the file `explcheck-utils.lua`:

  ``` lua
  local utils = require("explcheck-utils")
  local first_group_results = utils.process_files({"first.tex", "second.tex"})
  local second_group_results = utils.process_files({"third.tex"})
  local third_group_results = utils.process_files({"fourth.tex"})
  ```

- Add a new command-line option `--files-from`. (#131)

  Use this option to read the list of expl3 files to check from a text file.

- Report a warning for needlessly ignored issues. (#130, #132)

  Needlessly ignored issues produce warning S105 (Needlessly ignored issue).

- Update the representation of segments according to [the work-in-progress TUG
  2025 paper][expltools-tug25-paper]. (#128, #133)

  Previously, calls and statements were tied to expl3 parts, similarly to
  groupings and tokens, and the notion of "nested calls" and "nested
  statements" was tackled ad-hoc. Following this change, syntactic and
  semantic analyses no longer operate on expl3 parts but on segments that
  represent blocks of either top-level or nested code in some expl3 part from
  some file in the current group of files.

  This more general notion of a block of code that may carry calls and
  statements makes it possible to dynamically support new kinds of segments
  without changing the logic of the code. Furthermore, segments can be
  easily referenced regardless of their files and expl3 parts of origin, and
  subdivided into "chunks of well-understood code", which will be the base data
  type for the flow analysis. Therefore, this change lays the groundwork for
  the implementation of the flow analysis, where we'll be working with a
  directed graph with chunks as the nodes.

- Recognize `T`- and `F`-type arguments as code segments. (#92, #136)

  This allows issues to be reported in true- and false-branches of conditional
  functions, even if these functions are unknown or nested.

- Report code coverage in the verbose human-readable output. (#134, #135)

  The code coverage provides an estimate of how well-understood a piece of code
  is. Circa 14% of all expl3 code and 2% of all TeX code in current TeX Live is
  considered well-understood. The cut-off for performing the flow analysis is
  likely going to be circa 95% well-understood expl3 tokens, so most code will
  initially only be analyzed using semantic analysis, not flow analysis.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Compare code coverage on TeX Live 2024 with a baseline. (#134, #135)

  This acts as an extra precaution against regressions. In general, changes
  should only increase the code coverage compared to the baseline.

## expltools 2025-08-18

### explcheck v0.12.0

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Postpone planned issue E417 (Multiply declared variable or constant) to flow
  analysis, under the identifier E519 and the same name. (#110, #112)

- Postpone planned issue E242 (Multiply defined message) to flow analysis,
  under the identifier E524 and the same name. (#110, #112)

- Plan for a weaker version of issue E522 (Too few arguments supplied to
  message) in semantic analysis under the identifier E425 and the same name.
  (#110, #112)

- Remove issues S205 (Malformed function name), S206 (Malformed variable or
  constant name), and S207 (Malformed quark or scan mark name) and replan them
  to semantic analysis under the identifiers S412, S413, and S414, respectively,
  and the same names. (reported by @u-fischer in #109, added in #117)

- Plan for a new issue E417 (Setting a variable as a constant). (#119)

- Unplan issues W419 (Using a token list variable or constant without
  an accessor) and E420 (Using non-token-list variable or constant without
  an accessor). (#121)

- Reclassify the planned errors E421 and E518 (Using an undefined variable or
  constant) as warnings W421 and W518, respectively. (#121)

- Unplan issues W424 and E521 (Setting an undefined message). (#127)

- Reclassify and rename the planned errors E426 and E522 (Too few arguments
  supplied to message) to W426 and W522 (Incorrect number of arguments supplied
  to message), respectively. (#127)

#### Development

This version of explcheck has implemented the following new features:

- Include contextual information in human-readable issue descriptions.
  (suggested by @u-fischer at TUG 2025, reported in #110, added in #112)

- Improve autodetection of expl3 for small example files. (c5ad7a4)

  Previously, we added a new Lua option `min_expl3like_material`, which would
  require at least 5 instances of expl3-like material for a file without
  standard expl3 delimiters to be recognized as expl3. However, this penalizes
  small example files, where there are only a few calls.

  After this change, the option has been renamed to
  `min_expl3like_material_count` and a new Lua option
  `min_expl3like_material_ratio` has been added that specifies the minimum
  portion of the file that must be occupied by expl3 material (defaults to 0.5,
  i.e. 50%) before it is automatically recognized as expl3 regardless.

- Make `% noqa` comments at the beginning of a file silence issues everywhere.
  (suggested by @FrankMittelbach at TUG 2025, reported in #111, added in #116)

- Add more support for semantic analysis. (#117..#122, #127)

  This adds support for all remaining issues from Section 4 of the document
  titled [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

   1. S412 (Malformed function name)
   2. S413 (Malformed variable or constant name)
   3. S414 (Malformed quark or scan mark name)
   4. W415 (Unused variable or constant)
   5. W416 (Setting an undeclared variable)
   6. E417 (Setting a variable as a constant)
   7. E418 (Setting a constant)
   8. W419 (Using an undeclared variable or constant)
   9. E420 (Locally setting a global variable)
  10. E421 (Globally setting a local variable)
  11. T422 (Using a variable of an incompatible type)
  12. W423 (Unused message)
  13. E424 (Using an undefined message)
  14. E425 (Incorrect parameters in message text)
  15. W426 (Incorrect number of arguments supplied to message)
  16. E427 (Comparison conditional without signature `:nnTF`)

- Add Lua option `suppressed_issue_map`. (#102, #126)

  This option defines a mapping between issues that suppress one or more
  other issues. At this point, this option only maps issue W200 ("Do not use"
  argument specifiers) to issues S412, S413, and S414, so that defining
  functions, variables, and constants with malformed names and a "do not use"
  specifier (`:D`) only produces issue W200 and not also S412, S413, and S414.

  In the future, this option will be highly used for issues from the flow
  analysis that have a weaker version in the semantic analysis. In these cases,
  the weaker version will always suppress the stronger version of an issue.

- Make the Lua option `ignored_options`, the command-line option
  `--ignored-options`, the TeX comments `% noqa` and the Lua function
  `issues:ignore()` treat the issue identifiers as prefixes. (#123, #125)

  This allows you to e.g. ignore all style warnings on the current line with
  `% noqa: s`, all general warnings that originate from the semantic analysis
  with `--ignored-issues=W4`, etc.

- Add Lua option `stop_after`. (#124, #126)

  This option allows you to specify after which processing step the analysis
  should stop. If an advanced processing step reports false positive issues
  on a complex expl3 file, this option can be used to reduce the number of
  false positive detections.

- Add Lua option `stop_early_when_confused`. (#124, #126)

  This option, which is enabled by default, allows the processing steps to
  indicate that they are confused by the results of the previous processing
  steps and stop any further processing. If an advanced processing step reports
  false positive issues, then this option should stop the step from running
  and reduce the number of false positive detections.

#### Fixes

This version of explcheck has fixed the following bugs:

- Prevent command-line option `--no-config-file` from raising the error
  `Config file "" does not exist`.
  (reported by @muzimuzhi in #107, fixed in 41446d0)

- Do not report issue W401 (Unused private function) for well-known and
  imported prefixes. (#115)

- Correctly parse indirect applications of creator functions via
  `\cs_generate_from_arg_count:NNnn`. (#118)

- Properly use lazy matching and backtracking in control sequence name patterns
  produced during the semantic analysis. (#120)

  Previously, only wildcards at the end of a name would function properly (lazy
  matching) and any partial matches by previous patterns would prevent any
  potential matches by future patterns (backtracking). Both limitations were
  due to parsing expression grammars (PEGs) being greedy and non-backtracking
  by default. As a result, many wildcards would not match even though they
  should have.

#### Continuous integration

This version of explcheck has made the following changes to our continuous
integration:

- Rename GitHub Action `teatimeguest/setup-texlive-action@v3` to `TeX-Live/...`.
  (reported by @pablogonz in markdown#576, fixed in 28ba10b5)

- Bump actions/checkout and actions/download-artifact from 4 to 5.
  (contributed by @dependabot in #113 and #114)

- Check Lua code blocks in `README.md` with luacheck. (1d21b97, 42f7504, 7b97271)

#### Distribution

This version of explcheck has made the following changes to our distribution:

- Install Bash in the Docker image. (e8c4a08)

## expltools 2025-06-24

### explcheck v0.11.0

#### Development

This version of explcheck has implemented the following new features:

- Detect base forms of deprecated conditional function names.
  (#95, c96332f, 3a4dfbf)

- Improve support for low-confidence function variant definitions. (#99)

  Previously, when unexpected material was encountered in variant argument
  specifiers, variants for all possible sets of specifiers were expected to be
  defined with low confidence. However, for base functions with many
  specifiers, this behavior was disabled because it would lead to a
  combinatorial explosion.

  After this change, all possible variants are efficiently encoded using a
  pattern, which allowed us to support arbitrarily many arguments.

- Recognize more argument specifiers in function (variant) definitions. (#99)

  This includes support for c-type csname arguments and non-n-type replacement
  text arguments. In the latter case, the replacement text is not analyzed and
  the function is assumed to be defined with unknown replacement text.

- Add support for detecting function use in c- and v-type arguments. (#99)

  Previously, if a function `\__example_foo:n` was defined and then used as
  `\use:c { __example_foo:n }`, issue W401 (Unused private function) would be
  raised. After this change, issues like W401 and W402 (Unused private function
  variant) are no longer reported in such cases.

  Furthermore, if a c- or v-type argument can only be partially understood,
  such as `\use:c { __example_foo: \unexpected }`, a pattern `__example_foo:*`
  is generated and functions whose name matches the pattern are marked as
  used with low confidence. However, such pattern is only produced when at
  least N tokens from the argument can be recognized, where N is given by a new
  Lua option `min_simple_tokens_in_csname_pattern` (default is 5 tokens).

- Require more context cues to determine that the whole file is in expl3 when
  the Lua option `expl3_detection_strategy` is set to "auto", which it is by
  default. (#99)

  Previously, any expl3-like material, as defined by the LPEG parser
  `expl3like_material`, would have been sufficient. However, several packages
  such as rcs and fontinst would place colons (:) directly after control
  sequences, confusing the detector. Therefore, N separate instances of
  expl3-like material are now required, where N is given by a new Lua option
  `min_expl3like_material` (default is 5 instances).

- Recognize indirect applications of creator functions via
  `\cs_generate_from_arg_count:NNnn` as function definitions. (#99)

- Add module `explcheck-latex3.lua` that includes LPEG parsers and other
  information extraction from LaTeX3 data files. (#99)

  This module was previously named `explcheck-obsolete.lua` and only included
  information about deprecated control sequences extracted from the file
  `l3obsolete.txt`. The new module also contains registered LaTeX module names
  extracted from the file `l3prefixes.csv`. This new information is used to
  determine whether a control sequence is well-known in order to reduce false
  positive detections of issues such as E408 (Calling an undefined function).

- Add more support for semantic analysis. (#99)

  This adds support for the following new issues from Section 4 of the document
  titled [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. T400[^t400] (Expanding an unexpandable variable or constant)
  2. E408[^e408] (Calling an undefined function)
  3. E411 (Indirect function definition from an undefined function)

  This concludes all planned issues from Section 4.1 (Functions and conditional
  functions) from this document.

 [^t400]: This issue has later been moved to Section 3 of the same document and
    renamed to T305, since it can be detected by the syntactic analysis already.

 [^e408]: By default, all standard library prefixes, defined by the parser
    `expl3_standard_library_prefixes`, as well as registered prefixes from the
    file `l3prefixes.csv` are excluded from this error.

    Besides well-known prefixes, you may also declare other imported prefixes
    using a new Lua option `imported_prefixes`. For example, here is how your
    config file `.explcheckrc` might look if you use the function
    `\precattl_exec:n` from the package precattl:

    ``` toml
    [defaults]
    imported_prefixes = ["precattl"]
    ```

- Add command-line options `--config-file` and `--no-config-file`. (suggested
  by @muzimuzhi in #101, implemented in #99)

- Add Lua option `fail_fast` that controls whether the processing of a file
  stops after the first step that produced any errors. The default value is
  `true`, which means that the processing stops after the first error. (#99)

#### Warnings and errors

This version of explcheck has made the following changes to the document titled
[_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

- Gray out issues that are only planned and not yet implemented. (#99)

- Remove the planned issue E406 (Multiply defined function). (#99)

  Semantic analysis wouldn't be able to distinguish between multiply defined
  functions and functions that are defined in different code paths that never
  meet.

- Remove issue W407 (Multiply defined function variant) and plan for a
  replacement issue W501 of the same name for the flow analysis. (#99)

  Semantic analysis can't distinguish between multiply defined variants and
  variants that are defined in different code paths that never meet.

- Merge the planned issues E408 (Calling an undefined function) and E409
  (Calling an undefined function variant) into E408. (#99)

- Plan for a flow-aware variant E504 (Function variant for an undefined
  function) of issue E405 of the same name. (#99)

- Add extra examples for planned issue E500 (Multiply defined function). (#99)

- Include functions `\*_count:N` in the planned issue T420 (Using a variable of
  an incompatible type). (suggested by @FrankMittelbach in latex3/latex3#1754,
  fixed in #97 and #99)

- Remove issue T400 (Expanding an unexpandable variable or constant) and create
  a corresponding issue T305 for the syntactic analysis. (#99)

- Plan for a flow-aware variant E506 (Indirect function definition from an
  undefined function) of issue E411 of the same name. (#99)

- Plan for issue E515 (Paragraph token in the parameter of a "nopar" function)
  and remove the item "Verifying the 'nopar' restriction on functions" from
  Section "Caveats". (#99)

#### Fixes

This version of explcheck has fixed the following bugs:

- Do not report issue E405 (Function variant for an undefined function) for
  standard functions from the modules ltmarks, ltpara, ltproperties, and
  ltsockets. (fixed in commit cb0713df, based on [a TeX StackExchange
  post][tse/739823/70941] by @cfr42)

- Do not report issue S206 (Malformed variable or constant name) when issue
  W200 ("Do not use" argument specifiers) is reported for the same control
  sequence. (reported by @muzimuzhi in #100, fixed in #99)

 [tse/739823/70941]: https://tex.stackexchange.com/a/739823/70941

- Mark file `explcheck.lua` as executable in archive `expltools.ctan.zip`.
  (suggested by @manfredlotz and @PetraCTAN in #98, fixed in #99)

## expltools 2025-05-29

### explcheck v0.10.0

#### Development

- Add more support for semantic analysis. (#86, #92)

  This adds support for the following new issues from Section 4 of the document
  titled [_Warnings and errors for the expl3 analysis tool_][warnings-and-errors]:

  1. W401 (Unused private function)
  2. W402 (Unused private function variant)
  3. T403 (Function variant of incompatible type)
  4. E404 (Protected predicate function)
  5. E405 (Function variant for an undefined function)
  6. W407 (Multiply defined function variant)

  After these changes, 6 out of 24 (25%) issues from this section are
  supported. Support for the remaining issues will be added in upcoming releases.

#### Fixes

- Report issue S205 (Malformed function name) also for conditional function
  definitions. (#86)

- In the command-line interface, do not consider arguments starting with `-`
  filenames. (contributed by @muzimuzhi in #83, fixed in #84)

- Fix issues with token mapping in syntactic analysis. (#86, #90)

- Do not report issue E300 (Unexpected function call argument) for potential
  partial applications. (#86)

- Improve the detection of LaTeX style files. (#86)

- Produce tokens for invalid characters if issue E209 (Invalid characters) is
  ignored. (#86)

#### Continuous integration

- Switch to the GitHub Action `softprops/action-gh-release` for automatic
  pre-releases. (added by @muzimuzhi in #82)

- Improve workflows for forked repositories.
  (reported by @muzimuzhi in #85, fixed in #87)

  Specifically, the name of the built docker image is now parametrized with
  `${{ github.repository }}` and the primary workflow now runs on push to any
  Git branch, not just the main branch.

- Split regression test results into files that contain all pathnames for which
  a specific issue was detected. (suggested by @koppor, added in #88)

- Continuously prune sections that correspond to non-existing files in the
  default config file `explcheck-config.toml`. (#86)

## expltools 2025-05-05

### explcheck v0.9.1

#### Fixes

- Do not crash when `% noqa` is used.
  (reported by @muzimuzhi in #79, fixed in #81)

- Allow any number of spaces and percent signs before `noqa`.
  (reported by @muzimuzhi in #80, fixed in #81)

#### Continuous integration

- Continuously prune the default config file `explcheck-config.toml`. (#78)

  The default config file `explcheck-config.toml` preconfigures many
  packages to prevent false positive detections of issues. However, as the
  capabilities of explcheck grow, many of these configurations are outdated
  and no longer necessary.

  This change adds a script `prune-explcheck-config.lua` that reads the default
  configuration and regression test results and then tests which parts of the
  configuration can be removed without affecting the results of the static
  analysis. Then, the script reminds the maintainer to remove these parts.

- Run CI every Monday morning, after the weekly TeX Live Docker image has
  released. (#78)

- Support simple `.tex` test files without associated `.lua` files. (#81)

#### Documentation

- Include the date of generation and the latest obsolete entry in the generated
  file `explcheck-obsolete.lua`. (#78)

## expltools 2025-04-25

### explcheck v0.9.0

#### Development

- Add basic support for semantic analysis and reading (nested) function
  definitions. (#75)

  None of the issues from Section 4 of the document titled [_Warnings and errors
  for the expl3 analysis tool_][warnings-and-errors] are recognized by
  explcheck yet. Support for (some of) these issues will be added in the next
  minor release.

 [warnings-and-errors]: https://github.com/witiko/expltools/releases/download/latest/warnings-and-errors.pdf

- Add error E304 (Unexpected parameter number) for incorrect parameter tokens
  in parameter and replacement texts of function definitions. (#75)

#### Fixes

- Exclude global scratch variables from issue S206 (Malformed variable or
  constant name). (reported by @fpantigny in #76, fixed in #77)

- Do not produce warning S204 (Missing stylistic whitespaces) in Lua code.
  (reported by @zepinglee in #29, fixed in #75)

#### Documentation

- Add a link to [a work-in-progress TUG 2025 paper][expltools-tug25-paper] to
  `README.md`. (8d4177b, 99ef3b9)

 [expltools-tug25-paper]: https://github.com/witiko/expltools-tug25-paper

## expltools 2025-04-01

### explcheck v0.8.1

#### Fixes

- Be more precise in detecting non-expl3 control sequences in expl3 parts.
  (reported by @callegar in #72, fixed in #74)

## expltools 2025-03-27

### explcheck v0.8.0

#### Development

- Add syntactic analysis. (#66)

- Add Lua option `verbose` and a command-line option `--verbose` that
  prints extra information in human-readable output. (#66)

  For example, here is the output of processing the files `markdown.tex` and
  `markdownthemewitiko_markdown_defaults.sty` of the Markdown package for TeX
  with TeX Live 2024:

  ```
  $ explcheck --verbose `kpsewhich markdown.tex markdownthemewitiko_markdown_defaults.sty`
  ```
  ```
  Checking 2 files

  Checking /usr/local/texlive/2024/texmf-dist/tex/generic/markdown/markdown.tex        OK

      File size: 103,972 bytes

      Preprocessing results:
      - Doesn't seem like a LaTeX style file
      - Six expl3 parts spanning 97,657 bytes (94% of file size):
          1. Between 48:14 and 620:11
          2. Between 637:14 and 788:4
          3. Between 791:14 and 2104:8
          4. Between 2108:14 and 3398:4
          5. Between 3413:14 and 4210:4
          6. Between 4287:14 and 4444:4

      Lexical analysis results:
      - 19,344 tokens in expl3 parts
      - 1,598 groupings in expl3 parts

      Syntactic analysis results:
      - 645 top-level expl3 calls spanning all tokens

  Checking /.../tex/latex/markdown/markdownthemewitiko_markdown_defaults.sty           OK

      File size: 34,894 bytes

      Preprocessing results:
      - Seems like a LaTeX style file
      - Seven expl3 parts spanning 18,515 bytes (53% of file size):
          1. Between 47:14 and 349:4
          2. Between 382:14 and 431:2
          3. Between 446:14 and 512:4
          4. Between 523:14 and 564:2
          5. Between 865:14 and 931:2
          6. Between 969:14 and 1003:2
          7. Between 1072:14 and 1328:2

      Lexical analysis results:
      - 3,848 tokens in expl3 parts
      - 366 groupings in expl3 parts

      Syntactic analysis results:
      - 69 top-level expl3 calls spanning 2,082 tokens (54% of tokens, ~29% of file size)

  Total: 0 errors, 0 warnings in 2 files

  Aggregate statistics:
  - 138,866 total bytes
  - 116,172 expl3 bytes (84% of total bytes) containing 23,192 tokens and 1,964 groupings
  - 714 top-level expl3 calls spanning 21,426 tokens (92% of tokens, ~77% of total bytes)
  ```

- Add Lua option `terminal_width` that determines the layout of the
  human-readable command-line output. (#66)

- Stabilize the Lua API of processing steps. (#64)

  All processing steps are now functions that accept the following arguments:
  1. The filename of a processed file
  2. The content of the processed file
  3. A registry of issues with the processed file (write-only)
  4. Intermediate analysis results (read-write)
  5. Options (read-only, optional)

#### Fixes

- During preprocessing, only consider standard delimiters of expl3 parts that
  are either not indented or not in braces. (discussed in #17, fixed in #66)

- During preprocessing, support `\endinput`, `\tex_endinput:D`, and
  `\file_input_stop:` as standard delimiters of expl3 parts. (#66)

- During preprocessing, do not produce warning W101 (Unexpected delimiters) for
  a `\ProvidesExpl*` after `\ExplSyntaxOn`. (#66)

- Prevent newlines from being recognized as catcode 15 (invalid) with Lua 5.2
  due to unreliable order of table keys. (#66)

#### Continuous integration

- Add regression tests for TeX Live 2024. (#66)

- Configure Dependabot version updates for GitHub Actions.
  (contributed by @koppor in #70)

## expltools 2025-02-25

### explcheck v0.7.1

#### Development

- Add support for config file sections `[package.…]` for specifying
  package-specific configuration. (#32, #57, #62, #63)

  For example, here is how you might configure the file `expl3-code.tex` from
  the package `l3kernel` in your configuration file `.explcheckrc`:

  ``` toml
  [package.l3kernel]
  expl3_detection_strategy = "always"
  ignored_issues = ["w200", "w202", "e208", "e209"]
  max_line_length = 140
  ```

- Add value `"never"` for the command-line option `--expl3-detection-strategy`
  and the Lua option `expl3_detection_strategy`. (#63)

- Pre-configure all remaining expl3 files from current TeX Live with more than
  1 error in <https://koppor.github.io/explcheck-issues/>. (#32, #57, #62, #63,
  4bf5597e, d074dbef)

## expltools 2025-02-24

### explcheck v0.7.0

#### Development

- Generate a static web site for the exploration of issues in all expl3 files
  from TeX Live. (discussed with @norbusan and @koppor in #28 and #32,
  implemented in <https://github.com/koppor/explcheck-issues> by @koppor)

  The web side is available here: <https://koppor.github.io/explcheck-issues/>.

- Add support for config file sections `[filename."…"]` for specifying
  file-specific configuration. (#32, #57, #62)

  For example, here is how you might configure a file `expl3-code.tex` from
  your configuration file `.explcheckrc`:

  ``` toml
  [filename."expl3-code.tex"]
  expl3_detection_strategy = "always"
  ignored_issues = ["w200", "w202", "e208", "e209"]
  max_line_length = 140
  ```

- Pre-configure well-known files from current TeX Live with more than 100 error
  detections in <https://koppor.github.io/explcheck-issues/>. (#32, #57, #62)

- Add command-line option `--error-format` and Lua option `error_format`.
  (discussed with @koppor in koppor/errorformat-to-html#2, added in #40,
  5034639, and #43)

  This allows users to specify Vim's quickfix errorformat used for the
  machine-readable output when the command-line option `--porcelain` or the Lua
  option `porcelain` is enabled.

- Add command-line option `--expl3-detection-strategy` and Lua option
  `expl3_detection_strategy`. (drafted and discussed with @koppor in #38,
  added in #49)

- Add command-line option `--make-at-letter` and Lua option `make_at_letter`.
  (discussed with @zepinglee in #30 and #36, added in #61)

  These options determine how the at sign (`@`) should be tokenized. The
  default value `"auto"` automatically determines the category code based on
  context cues.

#### Fixes

- Prevent false positive E102 (Unknown argument specifiers) detections for
  control sequences with multiple colons (`::`). (#62)

- Ensure that whole files are considered to be in expl3 when the Lua option
  `expl3_detection_strategy` is set to `"always"`, even when the files contain
  standard delimiters `\ProvidesExpl*`. (#62)

  This also prevents false positive E102 (expl3 material in non-expl3 parts)
  detections.

- Only report warning S103 (Line too long) in expl3 parts. (#38, #49)

- In machine-readable output, report the line and column number 1 for file-wide
  issues. (reported by @koppor in #39, fixed in #40)

- Exclude comments from maximum line length checks. (reported by @muzimuzhi in
  #27, fixed in #43, #58, and #59)

  This includes spaces before the comments.

- Always accept both lower- and upper-case issue identifiers. (reported by
  @muzimuzhi in #26, fixed in #44)

  This includes Lua options and configuration files, in addition to
  command-line options and inline TeX comments.

- Exclude "weird" argument specifiers (`:w`) from warning W200. (reported by
  @muzimuzhi in #25, fixed in #45)

- Remove error E203 (Removed control sequences). (reported by @koppor in #53,
  fixed in #54)

- Fix two instances of explcheck crashing while processing input files.
  (reported by @koppor in #31, fixed in #52 and #59)

- Do not recognize `@` as a part of an expl3 control sequence.
  (reported by @zepinglee in #30 and #37, fixed in #60)

  This prevents warnings S205 and S206 for LaTeX2e control sequence
  (re)definitions.

#### Deprecation

- Deprecate the command-line option `--expect-expl3-everywhere` and remove the
  Lua option `expect_expl3_everywhere`. (#49)

  Use the command-line option `--expl3-detection-strategy=always` or the
  corresponding Lua option `expl3_detection_stragegy = "always"` instead.

- Deprecate the default config file section `[options]`. (#62)

  Rename the section to `[defaults]` instead.

#### Documentation

- Add SPDX license identifier to `README.md`. (added by @koppor in #50)

- Link a list of all currently supported issues from `README.md`.
  (added by @koppor in #51)

- Link <https://koppor.github.io/explcheck-issues/> from `README.md`.
  (#28, #32, b774ba77)

#### Continuous integration

- Continuously run explcheck on all packages in historical TeX Live Docker
  images. (suggested by @hansonchar in #28 and #31, added in #52 and #56)

- Use ShellCheck to check code style of Bash scripts. (#61)

#### Housekeeping

- Make off-by-one errors less likely when working with byte ranges.
  (#47, #48, 13ebfc6e, a0923d06)

#### Artwork

- Add artwork by https://www.quickcartoons.com/ to directory `artwork/`.
  (566769b)

## expltools 2025-01-20

### explcheck v0.6.1

#### Fixes

- Correctly read option `warnings_are_errors` from file `.explcheckrc`.
  (e351fdd)

## expltools 2025-01-16

### explcheck v0.6.0

#### Development

- Add support for TOML configuration files. (#24)

  You may configure the tool by placing a configuration file named
  `.explcheckrc` in the current working directory.

  For example, the following configuration file would increase the maximum line
  length before the warning S103 (Line too long) is produced from 80 to 120
  characters and also disable the warnings W100 (No standard delimiters) and
  S204 (Missing stylistic whitespaces):

  ``` toml
  [options]
  max_line_length = 120
  ignored_issues = ["w100", "s204"]
  ```

#### Fixes

- Do not require lower-case identifiers in the command-line option
  `--ignored-issues`. (f394d38c)

#### Distribution

- Add Lua library `lfs` to Docker image `ghcr.io/witiko/expltools/explcheck`.
  (4f9f26f)

  This enables additional functionality, such as suggesting which `.ins` file
  the user should process with TeX to extract expl3 code from a `.dtx` archive.

## expltools 2025-01-15

### explcheck v0.5.0

#### Development

- Add support for ignoring file-wide issues and issues on a single line using
  TeX comments. (#23)

  For example, a comment `% noqa` will ignore any issues on the current line,
  whereas a comment `% noqa: W100, S204` will ignore the file-wide warning W100
  (No standard delimiters) and the warning S204 (Missing stylistic whitespaces)
  on the current line.

- Add command-line option `--ignored-issues` and Lua option `ignored_issues`
  for ignoring issues. (#23)

  For example, `--ignored-issues=w100,s204` will ignore the file-wide warning
  W100 (No standard delimiters) and all warnings S204 (Missing stylistic
  whitespaces).

#### Fixes

- Correctly shorten long names of files from the current working directory in
  the command-line output. (#23)

- Correctly parenthesize and order LPEG parsers in the file
  `explcheck-obsolete.lua`. (#23)

- Do not produce warning S204 (Missing stylistic whitespaces) for non-expl3,
  empty, or one-character names of control sequences. (#23)

- Do not produce warning S204 (Missing stylistic whitespaces) for an empty
  grouping (`{}`). (#23)

- Do not produce warning S204 (Missing stylistic whitespaces) for a parameter
  before begin grouping (`#1{`). (#23)

- Do not produce S204 (Missing stylistic whitespaces) for a comma immediately
  after a control sequence. (505608f9)

- Do not produce warnings S205 (Malformed function name) and S206 (Malformed
  variable or constant name) for non-expl3 functions, variables, and constants.
  (#23)

- Do not produce warnings S206 (Malformed variable or constant name) for
  variable and constant names that contain names of built-in types such as
  `\c_module_constant_clist_tl` containing `clist`. (#23)

## expltools 2025-01-14

### explcheck v0.4.0

#### Development

- Add lexical analysis. (#21)

#### Fixes

- Do not detect error E102 (expl3 material in non-expl3 parts) when the
  command-line option `--expect-expl3-everywhere` has been specified. (#21)

## expltools 2024-12-23

### explcheck v0.3.0

#### Development

- Add option `--expect-expl3-everywhere` to ignore \ExplSyntaxOn and Off.
  (discussed with @muzimuzhi in #17, added in #19)

- Add short-hand command-line option `-p` for `--porcelain`.
  (suggested by @FrankMittelbach in #8, added in #19)

- Add file `explcheck-config.lua` with the default configuration of explcheck. (#19)

  You may place a file named `explcheck-config.lua` with your own configuration
  in your repository to control the behavior of explcheck.

  Note that the configuration options are provisional and may be changed or
  removed before version 1.0.0. Furthermore, support for configuration YAML
  files that will allow you to specify different configuration for different
  .tex files is envisioned for a future release and will be the recommended way
  to configure explcheck.

#### Fixes

- Make the detection of error E102 (expl3 material in non-expl3 parts) more precise.
  (discussed with @cfr42 in #18, fixed in #19)

- Use a less naïve parser of TeX comments to improve the detection of issues
  W100 and E102. (reported by @FrankMittelbach in #8, fixed in #16)

#### Documentation

- State in the output of `explcheck --help` that command-line options are
  provisional and subject to change. (discussed with @FrankMittelbach and
  @muzimuzhi in #8 and #17, added in #19)

- Display the default maximum line length in the output of `explcheck --help`. (#19)

- Rename E102 to "expl3 material in non-expl3 parts".
  (discussed with @cfr42 in #18, added in #19)

## expltools 2024-12-13

### explcheck v0.2.0

#### Development

- Add a command-line option `--porcelain` for machine-readable output.
  (suggested by @FrankMittelbach in #8, added in #15)

  See <https://github.com/Witiko/expltools/pull/15#issuecomment-2542418484>
  and below for a demonstration of how you might set up your text editor, so
  that it automatically navigates you to lines with warnings and errors.

#### Fixes

- In the command-line interface, forbid the checking of .ins and .dtx files.
  Display messages that direct users to check the generated files instead.
  (reported by @josephwright and @FrankMittelbach in #8, fixed in #14)

- Expect both backslashes and forward slashes when shortening pathnames. (#14)

- Correctly pluralize "1 file" on the first line of command-line output. (#14)

#### Documentation

- Normalize the behavior and documentation of functions `get_*()` across files
  `explcheck/build.lua`, `explcheck/test.lua`, and `explcheck-cli.lua`. (#14)

## expltools 2024-12-09

### explcheck v0.1.1

#### Fixes

- In LuaTeX, initialize Kpathsea Lua module searchers first.
  (reported by @josephwright, Lars Madsen, and Philip Taylor on
  [tex-live@tug.org][tex-live-02] and by @muzimuzhi in #9,
  fixed on [tex-live@tug.org][tex-live-03] by @gucci-on-fleek)

- Allow spaces between arguments of `\ProvidesExpl*` commands.
  (reported by @u-fischer and @josephwright in #7, fixed in #13)

 [tex-live-02]: https://tug.org/pipermail/tex-live/2024-December/050958.html
 [tex-live-03]: https://tug.org/pipermail/tex-live/2024-December/050968.html

#### Documentation

- Include explcheck version in the command-line interface.
  (reported in #10, fixed in #13)

- Hint in the file `README.md` that .dtx files are not well-supported.
  (reported by @josephwright in #8, added in #13)

- Show in the file `README.md` how explcheck can be used from Lua code. (#13)

- Include instructions about using l3build in the file `README.md`.
  (reported in #11, added in #13)

#### Continuous integration

- Add `Dockerfile`, create Docker image, and mention it in the file `README.md`.
  (discussed in #12, added in #13)

## expltools 2024-12-04

### explcheck v0.1

#### Development

- Implement preprocessing. (#5)

#### Documentation

- Add `README.md`. (suggested by @Skillmon in #1, fixed in #2)
- Update to Markdown 3. (#3)
- Use the expl3 prefix `expltools`. (#3)
- Add project proposal. (#4)

#### Continuous integration

- Use small Docker image. (#3)

#### Distribution

- Make changes to the CTAN archive following a discussion with TeX Live developers
  on [tex-live@tug.org][tex-live-01] and with CTAN maintainers. Many thanks
  specifically to Petra Rübe-Pugliese, Reinhard Kotucha, and Zdeněk Wagner.

 [tex-live-01]: https://tug.org/pipermail/tex-live/2024-December/050952.html
