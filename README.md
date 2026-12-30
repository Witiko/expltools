# Expltools: Development tools for expl3 programmers

This repository contains the code and documentation of an expl3 static analysis tool `explcheck` outlined in the following devlog posts:

1. [Introduction][1]
2. [Requirements][2]
3. [Related work][3]
4. [Design][4]

On September 6, 2024, the tool has been [accepted for funding][5] by [the TeX Development Fund][6].
The full text of the project proposal, which summarizes devlog posts 1–4 is available [here][7].

These devlog posts chronicle the latest updates and progress in the ongoing development of the tool:

5. [Frank Mittelbach in Brno, first public release of explcheck, and expl3 usage statistics][8] from Dec 5, 2024
6. [A flurry of releases, CSTUG talk, and what's next][9] from December 19, 2024
7. [Lexical analysis and a public website listing issues in current TeX Live][12] from February 24, 2025
8. [Syntactic analysis][13] from March 27, 2025
9. [Semantic analysis][15] from August 18, 2025
10. [Expltools goes to India][16] from July 22, 2025
11. [Inter-file dependencies, segments, and code coverage][17] from September 30, 2025
12. [Expltools goes to Canada][18] from September 2, 2026
13. [Reaching definitions and expandability][19] from November 24, 2026
14. [Return values, conditional branching, and how reaching definitions converge][20] from December 30, 2026

The article [Expltools: Development tools for expl3 programmers][14], forthcoming in a future issue of _TUGboat_, is a work in progress that summarizes the devlog posts and provides a coherent overview of the current state of the tool.

In the future, this repository may also contain the code of other useful development tools for expl3 programmers, such as a command-line utility similar to `grep` that will ignore whitespaces and newlines as well as other tools.

 [1]: https://witiko.github.io/Expl3-Linter-1/
 [2]: https://witiko.github.io/Expl3-Linter-2/
 [3]: https://witiko.github.io/Expl3-Linter-3/
 [4]: https://witiko.github.io/Expl3-Linter-4/
 [5]: https://tug.org/tc/devfund/grants.html
 [6]: https://tug.org/tc/devfund/application.html
 [7]: https://tug.org/tc/devfund/documents/2024-09-expltools.pdf
 [8]: https://witiko.github.io/Expl3-Linter-5/
 [9]: https://witiko.github.io/Expl3-Linter-6/
 [10]: https://github.com/witiko/expltools/releases/download/latest/warnings-and-errors.pdf
 [11]: https://koppor.github.io/explcheck-issues/
 [12]: https://witiko.github.io/Expl3-Linter-7/
 [13]: https://witiko.github.io/Expl3-Linter-8/
 [14]: https://github.com/Witiko/expltools-tug27-paper
 [15]: https://witiko.github.io/Expl3-Linter-9/
 [16]: https://witiko.github.io/Expl3-Linter-10/
 [17]: https://witiko.github.io/Expl3-Linter-11/
 [18]: https://witiko.github.io/Expl3-Linter-12/
 [19]: https://witiko.github.io/Expl3-Linter-13/
 [20]: https://witiko.github.io/Expl3-Linter-14/

## Usage

You may browse the results of the tool on all packages in current TeX Live [here][11].

You may also use the tool from the command line as follows:

```
$ explcheck [options] [.tex, .cls, and .sty files]
```

Furthermore, you may also use the tool from your own Lua code by importing the corresponding files `explcheck-*.lua`.
For example, here is Lua code that applies the preprocessing step to the code from a file named `code.tex`:

``` lua
-- LuaTeX users must initialize Kpathsea Lua module searchers first.
local using_luatex, kpse = pcall(require, "kpse")
if using_luatex then
  kpse.set_program_name("texlua", "explcheck")
end

-- Process file "code.tex" and print warnings and errors.
local utils = require("explcheck-utils")
local pathnames = {"code.tex"}
local results = utils.process_files(pathnames)

print(
  "There were " .. #results[1].issues.warnings .. " warnings, "
  .. "and " .. #results[1].issues.errors .. " errors "
  .. "in the file " .. results[1].pathname .. "."
)
```

Next, you may also use the tool from continuous integration workflows using the Docker image `ghcr.io/witiko/expltools/explcheck`.
For example, here is a GitHub Actions workflow file that applies the tool to all .tex files in a Git repository:

``` yaml
name: Check expl3 code
on:
  push:
jobs:
  check-code:
    runs-on: ubuntu-latest
    container:
      image: ghcr.io/witiko/expltools/explcheck
    steps:
      - uses: actions/checkout@v7
      - run: explcheck *.tex
```

## Configuration

You may configure the tool using command-line options.

For example, the following command-line options would increase the maximum line length before the warning S103 (Line too long) is produced from 80 to 120 characters and also disable the warnings W100 (No standard delimiters) and all style warnings S\*.

``` sh
$ explcheck --max-line-length=120 --ignored-issues=w100,S *.tex
```

Use the command `explcheck --help` to list the available options.

You may also configure the tool by placing a configuration file named `.explcheckrc` in the current working directory.
For example, here is a configuration file that applies the same configuration as the above command-line options:

``` toml
max_line_length = 120
ignored_issues = ["w100", "S"]
```

You may also configure the tool from within your Lua code.
For example, here is how you would apply the same configuration in the Lua example from the previous section:

``` lua
-- LuaTeX users must initialize Kpathsea Lua module searchers first.
local using_luatex, kpse = pcall(require, "kpse")
if using_luatex then
  kpse.set_program_name("texlua", "explcheck")
end

-- Process file "code.tex" and print warnings and errors.
local utils = require("explcheck-utils")
local pathnames = {"code.tex"}
local options = {
  max_line_length = 120,
  ignored_issues = {"w100", "S"},
}
local results = utils.process_files(pathnames, options)

print(
  "There were " .. #results[1].issues.warnings .. " warnings, "
  .. "and " .. #results[1].issues.errors .. " errors "
  .. "in the file " .. results[1].pathname .. "."
)
```

Command-line options, configuration files, and Lua code allow you to ignore certain warnings and errors everywhere.
To ignore them in just some of your expl3 code, you may use TeX comments.

For example, the comment `% noqa` ignores all issues on the current line; when placed at the top of the file, it suppresses issues for the entire file.
As another example, a comment `% noqa: w100, S` will ignore the file-wide warning W100 and also all style warnings on the current line.

A list of all currently supported issues is available [here][10].

## Notes to distributors

You can prepare the expltools bundle for distribution with the following two commands:

1. `l3build tag`: Add version numbers to file `explcheck-cli.lua` and create `explcheck-latex3.lua`.
2. `l3build ctan`: Run tests, build the documentation, and create a CTAN archive `expltools-ctan.zip`.

The file `explcheck.lua` should be installed in the TDS directory `scripts/expltools/explcheck`. Furthermore, it should be made executable and either symlinked to system directories as `explcheck` on Unix or have a wrapper `explcheck.exe` installed on Windows.

The files `explcheck-config.lua` and `explcheck-config.toml` must be installed in the same directory.

## Authors

Expltools was started and its initial development led by:

- Vít Starý Novotný (<witiko@mail.muni.cz>)
- Oliver Kopp (<kopp.dev@gmail.com>)

The project has since benefited from the work of many [contributors][].

 [contributors]: https://github.com/witiko/expltools/graphs/contributors?all=1

## License

This material is dual-licensed under GNU GPL 2.0 or later and LPPL 1.3c or later.

``` yaml
SPDX-License-Identifier: GPL-2.0-or-later OR LPPL-1.3c
```
