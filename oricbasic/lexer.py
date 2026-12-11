"""Tokenizer for Oric BASIC source.

The lexer understands the usual Oric / Microsoft style BASIC line format,
including keyword stuffing (``PRINT"HI"`` or ``FORI=1TO10``), hex constants
written as ``$FF``, comments introduced by REM or an apostrophe, and the
``:`` statement separator.
"""

from __future__ import annotations


class BasicError(Exception):
    def __init__(self, message, line=None):
        self.line = line
        if line is not None:
            message = "line %s: %s" % (line, message)
        super().__init__(message)


STATEMENT_KEYWORDS = {
    "PRINT", "LET", "IF", "THEN", "ELSE", "GOTO", "GOSUB", "RETURN", "ON",
    "FOR", "TO", "STEP", "NEXT", "DIM", "DATA", "READ", "RESTORE", "REM",
    "END", "STOP", "CLS", "TEXT", "POKE", "DEF", "FN", "CALL", "WAIT",
    "INPUT", "HIRES", "PLOT", "DRAW", "CIRCLE", "SOUND", "PLAY", "INK",
    "PAPER", "LOAD", "SAVE", "CLOAD", "CSAVE", "NEW", "RUN", "LIST",
    "GET", "CONT", "TRON", "TROFF", "SHOOT", "ZAP", "FILL",
}

FUNCTION_KEYWORDS = {
    "ABS", "SGN", "INT", "SQR", "RND", "PEEK", "LEN", "ASC", "CHR$", "STR$",
    "VAL", "LEFT$", "MID$", "RIGHT$", "TAB", "SPC", "KEY$", "FRE", "POS", "SIN",
    "COS", "TAN", "ATN", "EXP", "LOG", "PI", "TRUE", "FALSE", "EOF", "SCRN$",
}

OPERATOR_KEYWORDS = {"AND", "OR", "NOT", "MOD"}

KEYWORDS = STATEMENT_KEYWORDS | FUNCTION_KEYWORDS | OPERATOR_KEYWORDS

COMPARISONS = {"=", "<>", "<=", ">=", "<", ">"}


class Token:
    __slots__ = ("kind", "value", "line", "column")

    def __init__(self, kind, value, line, column):
        self.kind = kind
        self.value = value
        self.line = line
        self.column = column

    def __repr__(self):
        return "Token(%s,%r)" % (self.kind, self.value)


def _is_ident_start(char):
    return char.isalpha() or char == "_"


def _is_ident_char(char):
    return char.isalnum() or char in "_$"


def tokenize_line(text, number):
    """Tokenize one line, returning tokens excluding the trailing EOL."""
    tokens = []
    pos = 0
    length = len(text)
    while pos < length:
        char = text[pos]
        if char in " \t":
            pos += 1
            continue
        if char == "'":
            break
        if char == '"':
            end = pos + 1
            value = []
            while end < length:
                if text[end] == '"':
                    if end + 1 < length and text[end + 1] == '"':
                        value.append('"')
                        end += 2
                        continue
                    break
                value.append(text[end])
                end += 1
            if end >= length:
                raise BasicError("unterminated string", number)
            tokens.append(Token("string", "".join(value), number, pos))
            pos = end + 1
            continue
        if char.isdigit() or (char == "." and pos + 1 < length
                              and text[pos + 1].isdigit()):
            start = pos
            seen_dot = False
            while pos < length and (text[pos].isdigit() or text[pos] == "."):
                if text[pos] == ".":
                    if seen_dot:
                        break
                    seen_dot = True
                pos += 1
            if pos < length and text[pos] in "Ee":
                look = pos + 1
                if look < length and text[look] in "+-":
                    look += 1
                if look < length and text[look].isdigit():
                    pos = look
                    while pos < length and text[pos].isdigit():
                        pos += 1
            tokens.append(Token("number", text[start:pos], number, start))
            continue
        if char == "$" and pos + 1 < length and text[pos + 1] in "0123456789abcdefABCDEF":
            start = pos
            pos += 1
            while pos < length and text[pos] in "0123456789abcdefABCDEF":
                pos += 1
            tokens.append(Token("number", str(int(text[start + 1:pos], 16)), number, start))
            continue
        if char == "&" and pos + 1 < length and text[pos + 1] in "Hh":
            start = pos
            pos += 2
            while pos < length and text[pos] in "0123456789abcdefABCDEF":
                pos += 1
            if pos == start + 2:
                raise BasicError("bad hex constant", number)
            tokens.append(Token("number", str(int(text[start + 2:pos], 16)), number, start))
            continue
        if _is_ident_start(char):
            start = pos
            while pos < length and _is_ident_char(text[pos]):
                pos += 1
            word = text[start:pos]
            emitted = classifier(word)
            if emitted is None:
                raise BasicError("unknown name %r" % word, number)
            seen_rem = False
            for kind, value in emitted:
                tokens.append(Token(kind, value, number, start))
                if kind == "keyword" and value == "REM":
                    seen_rem = True
            if seen_rem:
                break
            continue
        if char == "?":
            tokens.append(Token("keyword", "PRINT", number, pos))
            pos += 1
            continue
        matched = False
        for op in ("<>", "<=", ">="):
            if text.startswith(op, pos):
                tokens.append(Token("op", op, number, pos))
                pos += 2
                matched = True
                break
        if matched:
            continue
        if char in "+-*/^=<>;:,()":
            kind = "op" if char in "+-*/^=<>" else "punct"
            tokens.append(Token(kind, char, number, pos))
            pos += 1
            continue
        raise BasicError("unexpected character %r" % char, number)
    return tokens


def classifier(word):
    """Split an identifier into keyword and remainder tokens.

    Returns a list of (kind, value) or None if the word is not usable.
    """
    out = []
    rest = word
    while rest:
        upper = rest.upper()
        if upper in KEYWORDS:
            out.append(("keyword", upper))
            return out
        matched = None
        for keyword in sorted(KEYWORDS, key=len, reverse=True):
            if upper.startswith(keyword) and len(upper) > len(keyword):
                following = upper[len(keyword)]
                # only split when the remainder starts a new token
                if keyword in ("FN", "CHR$", "STR$", "LEFT$", "MID$",
                               "RIGHT$", "TAB", "SPC") and following.isdigit():
                    continue
                matched = keyword
                break
        if matched is None:
            break
        out.append(("keyword", matched))
        rest = rest[len(matched):]
    if not rest:
        return out
    if out:
        # keyword followed by a leftover: numbers only after THEN/GOTO, or
        # another identifier (keyword stuffing such as FNS, PRINTX).
        if rest[0].isdigit():
            number = ""
            while rest and (rest[0].isdigit() or rest[0] == "."):
                number += rest[0]
                rest = rest[1:]
            if rest:
                return None
            out.append(("number", number))
            return out
        if rest[0] == "$":
            return None
        more = classifier(rest)
        if more is None:
            return None
        return out + more
    if word.endswith("$"):
        base = word[:-1]
        if not base or not base[0].isalpha() or not base.replace("_", "a").isalnum():
            return None
        return [("ident", word)]
    if not word[0].isalpha():
        return None
    if not word.replace("_", "a").isalnum():
        return None
    return [("ident", word)]


def tokenize(source):
    """Tokenize a whole program into a list of (line number, tokens)."""
    lines = []
    for raw in source.splitlines():
        text = raw.strip()
        if not text:
            continue
        number = None
        pos = 0
        while pos < len(text) and text[pos].isdigit():
            pos += 1
        if pos:
            number = int(text[:pos])
            text = text[pos:]
        else:
            raise BasicError("missing line number in %r" % raw.strip())
        if not text.strip():
            lines.append((number, []))
            continue
        tokens = tokenize_line(text, number)
        lines.append((number, tokens))
    return lines
