#!/bin/sh
''''exec python3 "$0" "$@" # '''
"""
conventional_commits.sh - Conventional Commits Checker.

Checks the validity of commit messages based on Conventional Commits (v1.0.0).
https://www.conventionalcommits.org/en/v1.0.0/#summary
"""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Set, Tuple

SEVERITY_ORDER = {
    "Error": 0,
}

DEFAULT_ANGULAR_TYPES = (
    "feat",
    "fix",
    "build",
    "chore",
    "ci",
    "docs",
    "style",
    "refactor",
    "perf",
    "test",
    "revert",
)

GIT_EDITMSG_FILENAMES = {
    "COMMIT_EDITMSG",
    "MERGE_MSG",
    "SQUASH_MSG",
    "TAG_EDITMSG",
}

KNOWN_SPACED_TRAILERS_RE = re.compile(
    r"^(acked\s+by|signed\s+off\s+by|co\s+authored\s+by|reviewed\s+by|"
    r"reported\s+by|tested\s+by|suggested\s+by|helped\s+by|inspired\s+by)\s*(?::|\s+#)",
    re.IGNORECASE,
)

BREAKING_ANY_RE = re.compile(
    r"^(breaking(?:\s+|-)change)(.*)$",
    re.IGNORECASE,
)

VALID_BREAKING_RE = re.compile(r"^(BREAKING CHANGE|BREAKING-CHANGE): (.+)$")

VALID_STD_FOOTER_RE = re.compile(
    r"^([A-Za-z0-9]+(?:-[A-Za-z0-9]+)*)(?:: (.*\S.*)| #(.*\S.*))$"
)

KNOWN_SINGLE_WORD_TRAILERS = {
    "refs",
    "fixes",
    "closes",
    "resolves",
    "see",
    "bug",
    "issue",
    "ticket",
}

LIKELY_UNSEPARATED_TRAILER_RE = re.compile(
    r"^(?:"
    r"(?:Acked-by|Signed-off-by|Co-authored-by|Reviewed-by|Reported-by|"
    r"Tested-by|Suggested-by|Helped-by|Inspired-by|Based-on|"
    r"Refs|Fixes|Closes|Resolves|See|Change-Id|Bug|Issue):\s+\S.*"
    r"|[A-Za-z][A-Za-z0-9-]*\s+#\d+(?:\s*|\s+.*)$"
    r")$",
    re.IGNORECASE,
)

TYPE_RE = re.compile(r"^[A-Za-z](?:[A-Za-z0-9-]*[A-Za-z0-9])?$")
SCOPE_RE = re.compile(r"^[A-Za-z0-9._/-]+$")
SCISSOR_RE = re.compile(r"^#\s*-+\s*>8\s*-+\s*$")


class RuleViolation:
    def __init__(
        self,
        rule_id: str,
        severity: str,
        description: str,
        filepath: str,
        line: Optional[int],
        message: str,
        end_line: Optional[int] = None,
    ):
        self.rule_id = rule_id
        self.severity = severity  # Always "Error"
        self.description = description
        self.filepath = filepath
        self.line = line
        self.end_line = end_line
        self.message = message

    def sort_key(self):
        m = re.match(r"^(\d+)\.(\d+)(?:\s+(.*))?$", self.rule_id)
        if m:
            sec, subsec, name = int(m.group(1)), int(m.group(2)), m.group(3) or ""
            rule_sort = (sec, subsec, name)
        else:
            rule_sort = (999, 999, self.rule_id)
        return (
            SEVERITY_ORDER.get(self.severity, 99),
            rule_sort,
            self.filepath,
            self.line if self.line is not None else 0,
            self.end_line
            if self.end_line is not None
            else (self.line if self.line is not None else 0),
        )


def preprocess_commit_message(
    raw_message: str, strip_comments: bool = False
) -> List[str]:
    normalized = raw_message.replace("\r\n", "\n").replace("\r", "\n")
    lines = normalized.split("\n")

    if strip_comments:
        cleaned: List[str] = []
        for line in lines:
            if SCISSOR_RE.match(line):
                break
            if line.startswith("#"):
                continue
            cleaned.append(line)
        lines = cleaned

    while lines and lines[-1].strip() == "":
        lines.pop()

    return lines


class ConventionalCommitChecker:
    PREFIX_FORMAT_HINT = (
        "format as '<type>(<scope>): <description>' or '<type>: <description>' "
        "(optional '!' before ':', no whitespace in 'type(scope):', e.g. 'feat(api): add feature')"
    )

    def __init__(
        self,
        raw_message: str,
        source_name: str = "<commit-msg>",
        strip_comments: bool = False,
        allowed_types: Optional[Sequence[str]] = DEFAULT_ANGULAR_TYPES,
        ignore_merge: bool = False,
    ):
        self.raw_message = raw_message
        self.source_name = source_name
        self.strip_comments = strip_comments
        self.allowed_types: Optional[Set[str]] = (
            set(allowed_types) if allowed_types is not None else None
        )
        self.ignore_merge = ignore_merge
        self.violations: List[RuleViolation] = []

    def add_violation(
        self,
        rule_id: str,
        description: str,
        line: Optional[int],
        message: str,
        end_line: Optional[int] = None,
    ) -> None:
        self.violations.append(
            RuleViolation(
                rule_id=rule_id,
                severity="Error",
                description=description,
                filepath=self.source_name,
                line=line,
                message=message,
                end_line=end_line,
            )
        )

    def _validate_type(self, type_part: str) -> None:
        if not type_part:
            self.add_violation(
                "1.2 header.type",
                "Commit header must be prefixed with a valid type noun",
                1,
                "Commit type is missing before scope/colon",
            )
            return

        if any(c.isspace() for c in type_part):
            self.add_violation(
                "1.2 header.type",
                "Commit header must be prefixed with a valid type noun",
                1,
                f"Invalid commit type '{type_part}': type must not contain whitespace; {self.PREFIX_FORMAT_HINT}",
            )
            return

        if not TYPE_RE.match(type_part):
            self.add_violation(
                "1.2 header.type",
                "Commit header must be prefixed with a valid type noun",
                1,
                f"Invalid commit type '{type_part}': type must be a noun starting with a letter (letters, digits, hyphens only)",
            )
            return

        if self.allowed_types is not None and type_part not in self.allowed_types:
            allowed_list = ", ".join(sorted(self.allowed_types))
            if any(t.lower() == type_part.lower() for t in self.allowed_types):
                self.add_violation(
                    "1.2 header.type",
                    "Commit header must be prefixed with a valid type noun",
                    1,
                    f"Commit type '{type_part}' has invalid case; allowed types are case-sensitive ({allowed_list})",
                )
            else:
                self.add_violation(
                    "1.2 header.type",
                    "Commit header must be prefixed with a valid type noun",
                    1,
                    f"Commit type '{type_part}' is not in allowed types ({allowed_list})",
                )

    def _validate_scope(self, scope_inner: str) -> None:
        if scope_inner == "":
            self.add_violation(
                "1.3 header.scope",
                "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                1,
                "Scope inside '()' must not be empty",
            )
        elif scope_inner.strip() == "":
            self.add_violation(
                "1.3 header.scope",
                "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                1,
                f"Scope '({scope_inner})' must not be empty or contain whitespace; {self.PREFIX_FORMAT_HINT}",
            )
        elif any(c.isspace() for c in scope_inner):
            self.add_violation(
                "1.3 header.scope",
                "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                1,
                f"Scope '({scope_inner})' must not contain whitespace; {self.PREFIX_FORMAT_HINT}",
            )
        elif not SCOPE_RE.match(scope_inner) or not any(
            c.isalnum() for c in scope_inner
        ):
            self.add_violation(
                "1.3 header.scope",
                "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                1,
                f"Invalid scope '({scope_inner})': scope must consist of a valid noun/identifier",
            )

    def _check_header(self, header: str) -> None:
        if header.strip() == "":
            self.add_violation(
                "1.2 header.type",
                "Commit header must be prefixed with a valid type noun",
                1,
                "Header line must not be empty; commit must start with '<type>[optional scope][!]: <description>'",
            )
            return

        if header[0].isspace():
            self.add_violation(
                "1.2 header.type",
                "Commit header must be prefixed with a valid type noun",
                1,
                f"Leading whitespace before commit type is not allowed; {self.PREFIX_FORMAT_HINT}",
            )
            header = header.lstrip()

        if ":" not in header:
            self.add_violation(
                "1.5 header.separator",
                "Type/scope prefix must be followed immediately by ': '",
                1,
                f"Missing ': <description>' separator in commit header; {self.PREFIX_FORMAT_HINT}",
            )
            return

        prefix, after_colon = header.split(":", 1)

        if prefix != prefix.rstrip():
            stripped_prefix = prefix.rstrip()
            if stripped_prefix.endswith("!"):
                self.add_violation(
                    "1.4 header.breaking",
                    "Optional '!' breaking-change indicator must appear immediately before ':'",
                    1,
                    f"Whitespace between '!' and ':' is not allowed; {self.PREFIX_FORMAT_HINT}",
                )
            else:
                self.add_violation(
                    "1.5 header.separator",
                    "Type/scope prefix must be followed immediately by ': '",
                    1,
                    f"Whitespace before ':' is not allowed; {self.PREFIX_FORMAT_HINT}",
                )
            prefix = stripped_prefix

        if prefix.endswith("!"):
            p_no_bang = prefix[:-1]
            if p_no_bang != p_no_bang.rstrip():
                self.add_violation(
                    "1.4 header.breaking",
                    "Optional '!' breaking-change indicator must appear immediately before ':'",
                    1,
                    f"Whitespace before '!' is not allowed; {self.PREFIX_FORMAT_HINT}",
                )
                p_no_bang = p_no_bang.rstrip()
            if "!" in p_no_bang:
                self.add_violation(
                    "1.4 header.breaking",
                    "Optional '!' breaking-change indicator must appear immediately before ':'",
                    1,
                    "Only a single '!' immediately before ':' is allowed",
                )
                p_no_bang = p_no_bang.replace("!", "")
        elif "!" in prefix:
            self.add_violation(
                "1.4 header.breaking",
                "Optional '!' breaking-change indicator must appear immediately before ':'",
                1,
                "'!' must appear immediately before ':' (after optional scope)",
            )
            p_no_bang = prefix.replace("!", "")
        else:
            p_no_bang = prefix

        if "(" in p_no_bang or ")" in p_no_bang:
            m = re.match(r"^(.*?)(\s*)\(([^()]*)\)$", p_no_bang)
            if m and "(" not in m.group(1) and ")" not in m.group(1):
                type_part, space_before_paren, scope_inner = (
                    m.group(1),
                    m.group(2),
                    m.group(3),
                )
                self._validate_type(type_part)
                if space_before_paren:
                    self.add_violation(
                        "1.3 header.scope",
                        "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                        1,
                        f"Whitespace between commit type and '(' is not allowed; {self.PREFIX_FORMAT_HINT}",
                    )
                self._validate_scope(scope_inner)
            else:
                malformed_msg = f"Malformed scope syntax in header prefix '{p_no_bang}'"
                if any(c.isspace() for c in p_no_bang):
                    malformed_msg = (
                        f"Malformed scope syntax in header prefix '{p_no_bang}' "
                        f"(whitespace is not allowed); {self.PREFIX_FORMAT_HINT}"
                    )
                self.add_violation(
                    "1.3 header.scope",
                    "Optional scope must be a non-empty noun enclosed in parentheses immediately after type",
                    1,
                    malformed_msg,
                )
                type_guess = re.split(r"[()]", p_no_bang, maxsplit=1)[0].strip()
                if type_guess:
                    self._validate_type(type_guess)
                else:
                    self._validate_type("")
        else:
            self._validate_type(p_no_bang)

        if after_colon == "":
            self.add_violation(
                "1.5 header.separator",
                "Type/scope prefix must be followed immediately by ': '",
                1,
                "Missing space after ':'",
            )
            self.add_violation(
                "1.6 header.description",
                "Commit description must immediately follow ': ' and must not be empty",
                1,
                "Commit description must not be empty",
            )
        elif not after_colon.startswith(" "):
            self.add_violation(
                "1.5 header.separator",
                "Type/scope prefix must be followed immediately by ': '",
                1,
                "Colon ':' must be followed immediately by a single space",
            )
            if after_colon.strip() == "":
                self.add_violation(
                    "1.6 header.description",
                    "Commit description must immediately follow ': ' and must not be empty",
                    1,
                    "Commit description must not be empty",
                )
        else:
            desc = after_colon[1:]
            if desc.strip() == "":
                self.add_violation(
                    "1.6 header.description",
                    "Commit description must immediately follow ': ' and must not be empty",
                    1,
                    "Commit description must not be empty",
                )
            elif desc[0].isspace():
                self.add_violation(
                    "1.5 header.separator",
                    "Type/scope prefix must be followed immediately by ': '",
                    1,
                    "Description must immediately follow ': ' without extra leading whitespace",
                )

    def _check_breaking_line(self, line: str, lineno: int) -> bool:
        """If line is a BREAKING CHANGE / BREAKING-CHANGE footer (valid or invalid),
        validate it and return True. Otherwise return False."""
        m_any = BREAKING_ANY_RE.match(line)
        if not m_any:
            return False

        token, rest = m_any.group(1), m_any.group(2)
        # Distinguish genuine footer attempt from prose like "Breaking change in v2 is..."
        if not (
            rest == ""
            or rest.startswith(":")
            or re.match(r"^\s+:", rest)
            or re.match(r"^\s+#", rest)
            or re.match(r"^\s+$", rest)
        ):
            return False

        if token not in ("BREAKING CHANGE", "BREAKING-CHANGE"):
            if token.upper() != token:
                self.add_violation(
                    "1.9 footer.breaking.case",
                    "BREAKING CHANGE / BREAKING-CHANGE footer token must be uppercase",
                    lineno,
                    f"Footer token '{token}' must be uppercase ('BREAKING CHANGE' or 'BREAKING-CHANGE')",
                )
            else:
                self.add_violation(
                    "1.10 footer.breaking.format",
                    "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                    lineno,
                    f"Footer token '{token}' must be 'BREAKING CHANGE' (single space) or 'BREAKING-CHANGE'",
                )

        if rest == "" or rest.strip() == "":
            self.add_violation(
                "1.10 footer.breaking.format",
                "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                lineno,
                f"'{token}' footer must be followed by ': <description>'",
            )
        elif re.match(r"^\s+:", rest):
            self.add_violation(
                "1.10 footer.breaking.format",
                "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                lineno,
                f"Whitespace before ':' is not allowed in '{token}' footer",
            )
            after_c = rest.split(":", 1)[1]
            if after_c.strip() == "":
                self.add_violation(
                    "1.10 footer.breaking.format",
                    "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                    lineno,
                    f"'{token}' footer must have a non-empty description",
                )
        elif re.match(r"^\s+#", rest):
            self.add_violation(
                "1.10 footer.breaking.format",
                "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                lineno,
                f"'{token}' footer must use ': ' separator instead of ' #'",
            )
        elif rest.startswith(":"):
            after_c = rest[1:]
            if after_c == "" or after_c.strip() == "":
                self.add_violation(
                    "1.10 footer.breaking.format",
                    "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                    lineno,
                    f"'{token}' footer must have a non-empty description",
                )
            elif not after_c.startswith(" "):
                self.add_violation(
                    "1.10 footer.breaking.format",
                    "BREAKING CHANGE footer must be followed by ': ' and a non-empty description",
                    lineno,
                    f"Missing space after ':' in '{token}' footer",
                )

        return True

    def _check_malformed_standard_footer(
        self,
        line: str,
        lineno: int,
        in_footer_section: bool,
        is_last_para: bool,
        has_active_footer: bool = False,
    ) -> bool:
        """Detect unambiguously malformed standard footers and return True if flagged."""
        m_spaced = KNOWN_SPACED_TRAILERS_RE.match(line)
        if m_spaced:
            self.add_violation(
                "1.11 footer.format",
                "Footers must use a word token (using '-' in place of whitespace), ':<space>' or '<space>#' separator, and a non-empty value",
                lineno,
                f"Footer token '{m_spaced.group(1)}' must use '-' in place of whitespace",
            )
            return True

        if not (in_footer_section or is_last_para):
            return False

        footer_desc = (
            "Footers must use a word token (using '-' in place of whitespace), "
            "':<space>' or '<space>#' separator, and a non-empty value"
        )

        # Hyphenated token (e.g. Acked-by, Reviewed-by, Signed-off-by)
        m_hyph = re.match(r"^([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)(.*)$", line)
        if m_hyph and m_hyph.group(1).upper() != "BREAKING-CHANGE":
            tok, rest = m_hyph.group(1), m_hyph.group(2)
            if re.match(r"^\s+:", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Whitespace before ':' is not allowed in footer '{tok}'",
                )
                return True
            if rest.startswith(":#"):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must use ': ' or ' #' separator (missing space after ':')",
                )
                return True
            if rest.startswith(":") and not rest.startswith("://"):
                after_c = rest[1:]
                if after_c.strip() == "":
                    self.add_violation(
                        "1.11 footer.format",
                        footer_desc,
                        lineno,
                        f"Footer '{tok}' must have a non-empty value",
                    )
                    return True
                if not after_c.startswith(" "):
                    self.add_violation(
                        "1.11 footer.format",
                        footer_desc,
                        lineno,
                        f"Missing space after ':' in footer '{tok}'",
                    )
                    return True
            if re.match(r"^\s+#\s*$", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must have a non-empty value after ' #'",
                )
                return True
            if re.match(r"^(?:\s{2,}|[^\S ]+)#\S*", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must use a single space before '#'",
                )
                return True

        # Single-word token mistakes (e.g. Refs:#123, Refs #, Fixes  #42, Refs : x)
        m_word = re.match(r"^([A-Za-z][A-Za-z0-9]*)(.*)$", line)
        if m_word:
            tok, rest = m_word.group(1), m_word.group(2)
            is_known_word = tok.lower() in KNOWN_SINGLE_WORD_TRAILERS
            if rest.startswith(":#"):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must use ': ' or ' #' separator (missing space after ':')",
                )
                return True
            if re.match(r"^\s+#\s*$", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must have a non-empty value after ' #'",
                )
                return True
            if re.match(r"^(?:\s{2,}|[^\S ]+)#\S*", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Footer '{tok}' must use a single space before '#'",
                )
                return True

            check_colon_word = (
                in_footer_section and (not has_active_footer or is_known_word)
            ) or (not in_footer_section and is_last_para and is_known_word)

            if check_colon_word and re.match(r"^\s+:", rest):
                self.add_violation(
                    "1.11 footer.format",
                    footer_desc,
                    lineno,
                    f"Whitespace before ':' is not allowed in footer '{tok}'",
                )
                return True
            if (
                check_colon_word
                and rest.startswith(":")
                and not rest.startswith("://")
                and not rest.startswith("::")
            ):
                after_c = rest[1:]
                if after_c.strip() == "":
                    self.add_violation(
                        "1.11 footer.format",
                        footer_desc,
                        lineno,
                        f"Footer '{tok}' must have a non-empty value",
                    )
                    return True
                if not after_c.startswith(" "):
                    self.add_violation(
                        "1.11 footer.format",
                        footer_desc,
                        lineno,
                        f"Missing space after ':' in footer '{tok}'",
                    )
                    return True

        return False

    def _is_valid_footer_start(self, line: str) -> bool:
        if VALID_BREAKING_RE.match(line):
            return True
        m = VALID_STD_FOOTER_RE.match(line)
        if not m:
            return False
        token = m.group(1)
        if token.upper() == "BREAKING-CHANGE":
            return token == "BREAKING-CHANGE"
        return True

    def _classify_paragraph_start(self, first_line: str) -> Tuple[bool, bool, bool]:
        m_brk = BREAKING_ANY_RE.match(first_line)
        starts_with_breaking = bool(
            m_brk
            and (
                m_brk.group(2) == ""
                or m_brk.group(2).startswith(":")
                or re.match(r"^\s+:", m_brk.group(2))
                or re.match(r"^\s+#", m_brk.group(2))
                or re.match(r"^\s+$", m_brk.group(2))
            )
        )
        starts_with_valid_footer = self._is_valid_footer_start(first_line)

        starts_with_malformed_trailer = bool(KNOWN_SPACED_TRAILERS_RE.match(first_line))
        if not starts_with_malformed_trailer and not first_line.startswith(
            ("http://", "https://")
        ):
            m_hyph = re.match(r"^([A-Za-z0-9]+(?:-[A-Za-z0-9]+)+)(.*)$", first_line)
            if m_hyph and m_hyph.group(1).upper() != "BREAKING-CHANGE":
                rest = m_hyph.group(2)
                if (
                    rest.startswith(":")
                    or re.match(r"^\s+:", rest)
                    or re.match(r"^\s+#", rest)
                ):
                    starts_with_malformed_trailer = True
            if not starts_with_malformed_trailer:
                m_word = re.match(r"^([A-Za-z][A-Za-z0-9]*)(.*)$", first_line)
                if m_word:
                    tok, rest = m_word.group(1), m_word.group(2)
                    if (
                        rest.startswith(":#")
                        or re.match(r"^\s+#\s*$", rest)
                        or re.match(r"^(?:\s{2,}|[^\S ]+)#\S*", rest)
                        or (
                            tok.lower() in KNOWN_SINGLE_WORD_TRAILERS
                            and (
                                (
                                    rest.startswith(":")
                                    and not rest.startswith(("://", "::"))
                                )
                                or re.match(r"^\s+:", rest)
                            )
                        )
                    ):
                        starts_with_malformed_trailer = True

        return (
            starts_with_breaking,
            starts_with_valid_footer,
            starts_with_malformed_trailer,
        )

    def _check_body_and_footers(self, lines: List[str]) -> None:
        if len(lines) <= 1:
            return

        # 1.7: Blank line immediately after header
        idx = 1
        if lines[idx].strip() != "":
            self.add_violation(
                "1.7 body.blank_line",
                "Body or footer must begin one blank line after the header description",
                2,
                "Missing blank line after commit header",
            )
            gap_after_header = 0
        else:
            gap_after_header = 0
            while idx < len(lines) and lines[idx].strip() == "":
                gap_after_header += 1
                idx += 1
            if gap_after_header > 1:
                self.add_violation(
                    "1.7 body.blank_line",
                    "Body or footer must begin one blank line after the header description",
                    2,
                    f"Expected exactly 1 blank line after header description, found {gap_after_header}",
                    end_line=1 + gap_after_header,
                )

        if idx >= len(lines):
            return

        # Split remaining lines into paragraphs: (gap_before, [(lineno, line_text), ...])
        paragraphs: List[Tuple[int, List[Tuple[int, str]]]] = []
        current_gap = gap_after_header
        while idx < len(lines):
            para_lines: List[Tuple[int, str]] = []
            while idx < len(lines) and lines[idx].strip() != "":
                para_lines.append((idx + 1, lines[idx]))
                idx += 1
            if para_lines:
                paragraphs.append((current_gap, para_lines))
            current_gap = 0
            while idx < len(lines) and lines[idx].strip() == "":
                current_gap += 1
                idx += 1

        num_paras = len(paragraphs)
        para_classes = [
            self._classify_paragraph_start(p_lines[0][1]) for _, p_lines in paragraphs
        ]
        footer_like = [brk or valid or mal for brk, valid, mal in para_classes]

        in_footer_section = False
        has_active_footer = False

        for p_idx, (gap_before, para_lines) in enumerate(paragraphs):
            is_last_para = p_idx == num_paras - 1
            first_lineno = para_lines[0][0]
            starts_with_breaking, starts_with_valid_footer, starts_with_malformed_trailer = (
                para_classes[p_idx]
            )
            all_remaining_footer_like = all(
                footer_like[k] for k in range(p_idx, num_paras)
            )

            # Check if a body paragraph has multiple blank lines right before entering footers
            if (
                not in_footer_section
                and p_idx > 0
                and (starts_with_breaking or all_remaining_footer_like)
                and gap_before > 1
            ):
                self.add_violation(
                    "1.8 footer.blank_line",
                    "Footers must be separated from the preceding body by one blank line",
                    first_lineno - gap_before,
                    f"Expected exactly 1 blank line before footer section, found {gap_before}",
                    end_line=first_lineno - 1,
                )

            if not in_footer_section and (
                starts_with_breaking or all_remaining_footer_like
            ):
                in_footer_section = True

            saw_body_prose_in_para = not in_footer_section

            for l_idx, (lineno, line) in enumerate(para_lines):
                is_breaking = self._check_breaking_line(line, lineno)
                if is_breaking:
                    if l_idx > 0 and saw_body_prose_in_para:
                        self.add_violation(
                            "1.8 footer.blank_line",
                            "Footers must be separated from the preceding body by one blank line",
                            lineno,
                            "Footer must be separated from the preceding body paragraph by one blank line",
                        )
                    in_footer_section = True
                    if VALID_BREAKING_RE.match(line):
                        has_active_footer = True
                    continue

                is_malformed = self._check_malformed_standard_footer(
                    line, lineno, in_footer_section, is_last_para, has_active_footer
                )
                if is_malformed:
                    if l_idx > 0 and saw_body_prose_in_para:
                        self.add_violation(
                            "1.8 footer.blank_line",
                            "Footers must be separated from the preceding body by one blank line",
                            lineno,
                            "Footer must be separated from the preceding body paragraph by one blank line",
                        )
                    in_footer_section = True
                    continue

                if (
                    not in_footer_section
                    and l_idx > 0
                    and saw_body_prose_in_para
                    and LIKELY_UNSEPARATED_TRAILER_RE.match(line)
                ):
                    self.add_violation(
                        "1.8 footer.blank_line",
                        "Footers must be separated from the preceding body by one blank line",
                        lineno,
                        "Footer must be separated from the preceding body paragraph by one blank line",
                    )
                    in_footer_section = True
                    has_active_footer = True
                    continue

                if in_footer_section and self._is_valid_footer_start(line):
                    has_active_footer = True

                if not in_footer_section:
                    saw_body_prose_in_para = True

    def check(self) -> List[RuleViolation]:
        lines = preprocess_commit_message(
            self.raw_message, strip_comments=self.strip_comments
        )
        if not lines:
            self.add_violation(
                "1.1 commit.empty",
                "Commit message must not be empty",
                1,
                "Commit message is empty or contains only whitespace/comments",
            )
            return self.violations

        if self.ignore_merge and lines[0].startswith("Merge "):
            return self.violations

        self._check_header(lines[0])
        self._check_body_and_footers(lines)
        return self.violations


def print_report(violations: List[RuleViolation]) -> int:
    if not violations:
        return 0

    groups: Dict[Tuple[str, str, str], List[RuleViolation]] = {}
    has_errors = False
    seen = set()

    for v in violations:
        sig = (v.rule_id, v.severity, v.filepath, v.line, v.end_line, v.message)
        if sig in seen:
            continue
        seen.add(sig)
        if v.severity == "Error":
            has_errors = True
        key = (v.rule_id, v.severity, v.description)
        if key not in groups:
            groups[key] = []
        groups[key].append(v)

    def group_sort_key(item):
        (r_id, sev, desc), _ = item
        m = re.match(r"^(\d+)\.(\d+)(?:\s+(.*))?$", r_id)
        if m:
            sec, subsec, name = int(m.group(1)), int(m.group(2)), m.group(3) or ""
            rule_sort = (sec, subsec, name)
        else:
            rule_sort = (999, 999, r_id)
        return (SEVERITY_ORDER.get(sev, 99), rule_sort)

    sorted_groups = sorted(groups.items(), key=group_sort_key)

    COLOR_RED = "\x1b[31m"
    COLOR_WHITE = "\x1b[97m"
    COLOR_LIGHT_GRAY = "\x1b[37m"
    COLOR_RESET = "\x1b[0m"

    for (rule_id, severity, description), v_list in sorted_groups:
        print(
            f"[[{COLOR_RED}{severity}{COLOR_RESET}]] {COLOR_WHITE}{rule_id}: {description}{COLOR_RESET}"
        )
        sorted_violations = sorted(
            v_list,
            key=lambda v: (
                v.filepath,
                v.line if v.line is not None else 0,
                v.end_line if v.end_line is not None else 0,
                v.message,
            ),
        )
        for v in sorted_violations:
            if v.line is None:
                loc = v.filepath
            elif v.end_line is not None and v.end_line > v.line:
                loc = f"{v.filepath}:{v.line}-{v.end_line}"
            else:
                loc = f"{v.filepath}:{v.line}"
            print(f"- at: {COLOR_WHITE}{loc}{COLOR_RESET}:")
            print(f"\t{COLOR_LIGHT_GRAY}{v.message}{COLOR_RESET}")
        print()

    return 1 if has_errors else 0


def _is_git_editmsg_path(path_str: str) -> bool:
    p = Path(path_str)
    if p.name in GIT_EDITMSG_FILENAMES:
        return True
    return ".git" in p.parts


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Conventional Commits Checker (v1.0.0)\nBy AvenReal"
    )
    parser.add_argument(
        "target",
        nargs="?",
        default=None,
        help="Commit message file path (e.g. .git/COMMIT_EDITMSG), '-' for stdin, or a commit message string",
    )
    parser.add_argument(
        "-f",
        "--file",
        dest="file_path",
        default=None,
        help="Read commit message from the specified file",
    )
    parser.add_argument(
        "-m",
        "--message",
        dest="message",
        default=None,
        help="Check the specified commit message string directly",
    )
    parser.add_argument(
        "--head",
        action="store_true",
        help="Check the latest commit message (HEAD) in the current git repository",
    )
    parser.add_argument(
        "--strip-comments",
        action="store_true",
        help="Strip git '#' comment lines and scissor diff sections before checking",
    )
    type_group = parser.add_mutually_exclusive_group()
    type_group.add_argument(
        "--allowed-types",
        default=None,
        help="Comma-separated list of allowed commit types, case-sensitive (e.g. feat,fix,docs,chore)",
    )
    type_group.add_argument(
        "--angular-types",
        action="store_true",
        help="Restrict commit types to standard Angular/commitlint types (default)",
    )
    type_group.add_argument(
        "--any-type",
        action="store_true",
        help="Allow any valid noun commit type instead of restricting to standard types",
    )
    parser.add_argument(
        "--ignore-merge",
        action="store_true",
        help="Ignore auto-generated git merge commit messages starting with 'Merge '",
    )

    raw_argv = sys.argv[1:]
    normalized_argv: List[str] = []
    i = 0
    saw_double_dash = False
    while i < len(raw_argv):
        arg = raw_argv[i]
        if arg == "--":
            saw_double_dash = True
            normalized_argv.append(arg)
            i += 1
        elif not saw_double_dash and arg in ("-m", "--message") and i + 1 < len(raw_argv):
            normalized_argv.append(f"--message={raw_argv[i + 1]}")
            i += 2
        else:
            normalized_argv.append(arg)
            i += 1

    args = parser.parse_args(normalized_argv)

    sources_specified = sum(
        1
        for flag in (
            args.target is not None,
            args.file_path is not None,
            args.message is not None,
            args.head,
        )
        if flag
    )
    if sources_specified > 1:
        parser.error("Specify only one commit message source (target, --file, --message, or --head)")

    allowed_types: Optional[List[str]] = list(DEFAULT_ANGULAR_TYPES)
    if args.any_type:
        allowed_types = None
    elif args.allowed_types is not None:
        allowed_types = [t.strip() for t in args.allowed_types.split(",") if t.strip()]
        if not allowed_types:
            parser.error("--allowed-types must contain at least one non-empty type")
    elif args.angular_types:
        allowed_types = list(DEFAULT_ANGULAR_TYPES)

    strip_comments = args.strip_comments
    source_name = "<commit-msg>"
    raw_message = ""

    if args.head:
        res = subprocess.run(
            ["git", "log", "-1", "--pretty=%B"],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            err = res.stderr.strip() or "Failed to read HEAD commit message from git"
            sys.stderr.write(f"Error: {err}\n")
            sys.exit(1)
        raw_message = res.stdout
        source_name = "HEAD"
    elif args.message is not None:
        raw_message = args.message
        source_name = "<commit-msg>"
    elif args.file_path is not None:
        p = Path(args.file_path)
        if not p.exists():
            sys.stderr.write(f"Error: file '{args.file_path}' does not exist\n")
            sys.exit(1)
        if not p.is_file():
            sys.stderr.write(f"Error: '{args.file_path}' is not a regular file\n")
            sys.exit(1)
        raw_message = p.read_text(encoding="utf-8", errors="replace")
        source_name = str(p)
        if _is_git_editmsg_path(str(p)):
            strip_comments = True
    elif args.target is not None:
        if args.target == "-":
            raw_message = sys.stdin.read()
            source_name = "<stdin>"
        else:
            p = Path(args.target)
            if p.exists():
                if p.is_dir():
                    sys.stderr.write(
                        f"Error: '{args.target}' is a directory, expected a commit message file or string\n"
                    )
                    sys.exit(1)
                raw_message = p.read_text(encoding="utf-8", errors="replace")
                source_name = str(p)
                if _is_git_editmsg_path(str(p)):
                    strip_comments = True
            else:
                raw_message = args.target
                source_name = "<commit-msg>"
    else:
        if sys.stdin.isatty():
            parser.error("No commit message provided (pass a file path, message string, --head, or pipe via stdin)")
        raw_message = sys.stdin.read()
        source_name = "<stdin>"

    checker = ConventionalCommitChecker(
        raw_message=raw_message,
        source_name=source_name,
        strip_comments=strip_comments,
        allowed_types=allowed_types,
        ignore_merge=args.ignore_merge,
    )
    violations = checker.check()
    exit_code = print_report(violations)
    sys.exit(exit_code)


if __name__ == "__main__":
    main()
