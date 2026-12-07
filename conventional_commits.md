# Conventional Commits Guide

This document lists all the commit message rules checked by `src/conventional_commits.sh` based on the [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/#summary) specification.

Every rule break is treated as an **Error** (there are **no warnings**). Any violation causes `src/conventional_commits.sh` to exit with status `1`.

---

## Commit Message Format

```text
<type>[optional scope][!]: <description>

[optional body]

[optional footer(s)]
```

---

## Summary of Rules

| Rule ID | Rule Name               | Severity | Short Description                                                                                       |
| ------- | ----------------------- | -------- | ------------------------------------------------------------------------------------------------------- |
| `1.1`   | `commit.empty`          | Error    | Commit message MUST NOT be empty or whitespace-only                                                     |
| `1.2`   | `header.type`           | Error    | Commit header MUST start with a valid allowed type noun (standard types by default; configurable via `--allowed-types` / `--any-type`) |
| `1.3`   | `header.scope`          | Error    | Optional scope MUST be a non-empty noun in parentheses `(...)` immediately after type                   |
| `1.4`   | `header.breaking`       | Error    | Optional `!` breaking-change indicator MUST appear immediately before `:` (after optional scope)        |
| `1.5`   | `header.separator`      | Error    | Type/scope/`!` prefix MUST be followed immediately by a colon and a single space `: `                   |
| `1.6`   | `header.description`    | Error    | Commit description MUST immediately follow `: ` and MUST NOT be empty                                   |
| `1.7`   | `body.blank_line`       | Error    | Body or footer MUST begin exactly one blank line after the header description                           |
| `1.8`   | `footer.blank_line`     | Error    | Footers MUST be separated from the preceding body by exactly one blank line                             |
| `1.9`   | `footer.breaking.case`  | Error    | `BREAKING CHANGE` / `BREAKING-CHANGE` footer token MUST be completely uppercase                         |
| `1.10`  | `footer.breaking.format`| Error    | `BREAKING CHANGE` / `BREAKING-CHANGE` footer MUST be followed by `: ` and a non-empty description       |
| `1.11`  | `footer.format`         | Error    | Footers MUST use a word token (using `-` for spaces), `:<space>` or `<space>#` separator, and a non-empty value |

---

## Detailed Rules

All checked rule breaks are **Errors (`1.X`)**:

- **`1.1 commit.empty` (Error)**: A commit message must not be empty, whitespace-only, or consist solely of git comment lines.
  - Invalid: `""`, `"   \n"`, `"# Please enter the commit message..."`
- **`1.2 header.type` (Error)**: The commit header (line 1) must begin at column 1 with a valid allowed type noun with no leading blank lines, leading whitespace, spaces inside the type, or non-noun symbols/leading digits. By default, commit types are restricted (case-sensitively) to the standard Conventional Commits / Angular types (`feat`, `fix`, `build`, `chore`, `ci`, `docs`, `style`, `refactor`, `perf`, `test`, `revert`), and may be customized via `--allowed-types` or relaxed to any valid noun via `--any-type`. When whitespace appears in the `type(scope):` prefix, the error message displays how to format `<type>(<scope>): <description>`.
  - Invalid: `": add feature"`, `" feat: add feature"`, `"123: add feature"`, `"feat fix: add feature"`, `"feat_1: add feature"`, `"yay: test"`, `"FEAT: add feature"`, `"Fix(API): add feature"`
  - Valid: `"feat: add feature"`, `"fix: resolve crash"`, `"docs: update README"`
- **`1.3 header.scope` (Error)**: An optional scope may follow the type and must consist of a single non-empty noun/identifier enclosed in parentheses `(...)` immediately after the type (no space before `(`, no empty `()`, no whitespace inside parentheses, no unmatched/nested parentheses, and no multiple scopes). When whitespace is found in `type(scope):`, the error message displays how to format it.
  - Invalid: `"feat(): add feature"`, `"feat (api): add feature"`, `"feat(my api): add feature"`, `"feat(api: add feature"`, `"feat(a)(b): add feature"`
  - Valid: `"feat(parser): parse arrays"`, `"fix(core/net): close socket"`, `"feat(API): preserve case"`
- **`1.4 header.breaking` (Error)**: An optional `!` breaking-change indicator in the header must appear after any optional scope and immediately before `:` (no `!` before scope, no whitespace before or after `!`, and at most one `!`).
  - Invalid: `"feat!(api): drop v1"`, `"feat !: drop v1"`, `"feat! : drop v1"`, `"feat!!: drop v1"`
  - Valid: `"feat!: drop v1"`, `"feat(api)!: drop v1"`
- **`1.5 header.separator` (Error)**: The `<type>[optional scope][!]` prefix must be immediately followed by a colon and a single space `: ` (no missing colon, no whitespace before `:`, no missing space after `:`, and no extra leading whitespace before the description).
  - Invalid: `"add feature"`, `"feat add feature"`, `"feat : add feature"`, `"feat:add feature"`, `"feat:  add feature"`, `"feat:\tadd feature"`
  - Valid: `"feat: add feature"`
- **`1.6 header.description` (Error)**: A non-empty short description must immediately follow `: ` on the header line.
  - Invalid: `"feat:"`, `"feat: "`, `"feat(api):   "`
  - Valid: `"feat: allow config extension"`
- **`1.7 body.blank_line` (Error)**: If a commit body or footer is present, it must begin exactly one blank line after the header description (neither missing the blank line nor separated by multiple blank lines).
  - Invalid:
    ```text
    feat: add feature
    This body has no blank line above it.
    ```
    or two blank lines between header and body/footer.
  - Valid:
    ```text
    feat: add feature

    This body begins one blank line after the description.
    ```
- **`1.8 footer.blank_line` (Error)**: Footers must be separated from the preceding commit body by exactly one blank line (neither attached directly to the previous body paragraph nor preceded by multiple blank lines).
  - Invalid:
    ```text
    feat: update config

    Updated configuration loader.
    BREAKING CHANGE: config schema changed
    ```
  - Valid:
    ```text
    feat: update config

    Updated configuration loader.

    BREAKING CHANGE: config schema changed
    ```
- **`1.9 footer.breaking.case` (Error)**: The `BREAKING CHANGE` (and synonymous `BREAKING-CHANGE`) footer token MUST be completely uppercase.
  - Invalid: `"breaking change: drop old API"`, `"Breaking Change: drop old API"`, `"Breaking-Change: drop old API"`
  - Valid: `"BREAKING CHANGE: drop old API"`, `"BREAKING-CHANGE: drop old API"`
- **`1.10 footer.breaking.format` (Error)**: A `BREAKING CHANGE` or `BREAKING-CHANGE` footer must be followed immediately by `:<space>` and a non-empty description (cannot omit `:`, cannot have whitespace before `:`, cannot omit the space after `:`, cannot use ` #`, and cannot have an empty description).
  - Invalid: `"BREAKING CHANGE:"`, `"BREAKING CHANGE:no space"`, `"BREAKING CHANGE : desc"`, `"BREAKING CHANGE #123"`
  - Valid: `"BREAKING CHANGE: environment variables now take precedence"`
- **`1.11 footer.format` (Error)**: Each standard footer must consist of a word token using `-` in place of whitespace (except `BREAKING CHANGE`), followed immediately by either `:<space>` or `<space>#`, followed by a non-empty string value.
  - Invalid: `"Acked by: Alice"`, `"Signed off by: Bob"`, `"Reviewed-by:Alice"`, `"Reviewed-by : Alice"`, `"Reviewed-by:"`, `"Refs:#123"`, `"Refs #"`
  - Valid: `"Reviewed-by: Z"`, `"Refs: #123"`, `"Fixes #42"`

### Specification Semantic Notes

Per Conventional Commits v1.0.0 (with case-sensitive `type(scope):` enforcement):
- `feat` MUST be used when a commit adds a new feature (`MINOR` in SemVer).
- `fix` MUST be used when a commit represents a bug fix (`PATCH` in SemVer).
- Breaking changes (`!` in header or `BREAKING CHANGE:` / `BREAKING-CHANGE:` footer) correlate with `MAJOR` in SemVer.
- The `type(scope):` prefix is case-sensitive (`FEAT:`, `Fix(API):` do not match lowercase default types `feat`, `fix`; scopes preserve case as written). Non-breaking-change footer tokens are case-insensitive (`Reviewed-By:` is valid); `BREAKING CHANGE` / `BREAKING-CHANGE` must be uppercase.
- Multi-paragraph bodies and multi-line footer values are permitted.

---

## CLI Options & Git Hook Usage

`src/conventional_commits.sh` supports the following command-line options:

- `target`: Commit message file path (e.g., `.git/COMMIT_EDITMSG`), `-` for stdin, or a commit message string.
- `-f <path>`, `--file <path>`: Read commit message from the specified file.
- `-m <msg>`, `--message <msg>`: Check the specified commit message string directly.
- `--head`: Check the latest commit message (`HEAD`) in the current git repository.
- `--strip-comments`: Strip git `#` comment lines and scissor diff sections (automatically enabled for `.git/COMMIT_EDITMSG` and similar git edit files).
- `--allowed-types <types>`: Comma-separated list of allowed commit types, case-sensitive (e.g., `feat,fix,docs,chore`), overriding the default standard types.
- `--angular-types`: Restrict commit types to standard Angular/commitlint types (`feat`, `fix`, `build`, `chore`, `ci`, `docs`, `style`, `refactor`, `perf`, `test`, `revert`) (enabled by default).
- `--any-type`: Allow any valid noun commit type instead of restricting to the default standard types.
- `--ignore-merge`: Ignore auto-generated git merge commit messages starting with `Merge `.

### Exit Codes

- `0`: Valid Conventional Commit message (no errors).
- `1`: One or more rule errors found (or unreadable file/git error).
- `2`: Invalid CLI arguments.

### Git Hook Setup

To validate commit messages automatically before a commit is finalized, use the git `commit-msg` hook (which receives the commit message file path as `$1`):

```sh
echo 'conventional_commits "$1"' >> .git/hooks/commit-msg
chmod +x .git/hooks/commit-msg
```
