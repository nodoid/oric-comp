"""Recursive descent parser for Oric BASIC.

Produces a small AST consumed by :mod:`oricbasic.codegen`.  Only constructs the
compiler can actually implement are accepted; anything else raises a
:class:`BasicError` naming the unsupported command so programs never silently
misbehave.
"""

from __future__ import annotations

from .lexer import BasicError, FUNCTION_KEYWORDS


class Node:
    def __init__(self, line=None):
        self.line = line


class Number(Node):
    def __init__(self, value, line=None):
        super().__init__(line)
        self.value = value


class StringLit(Node):
    def __init__(self, value, line=None):
        super().__init__(line)
        self.value = value


class VarRef(Node):
    def __init__(self, name, line=None):
        super().__init__(line)
        self.name = name

    @property
    def is_string(self):
        return self.name.endswith("$")


class ArrayRef(Node):
    def __init__(self, name, indices, line=None):
        super().__init__(line)
        self.name = name
        self.indices = indices

    @property
    def is_string(self):
        return self.name.endswith("$")


class BinOp(Node):
    def __init__(self, op, left, right, line=None):
        super().__init__(line)
        self.op = op
        self.left = left
        self.right = right


class UnOp(Node):
    def __init__(self, op, operand, line=None):
        super().__init__(line)
        self.op = op
        self.operand = operand


class FuncCall(Node):
    def __init__(self, name, args, line=None):
        super().__init__(line)
        self.name = name
        self.args = args


class FNCall(Node):
    def __init__(self, name, args, line=None):
        super().__init__(line)
        self.name = name
        self.args = args


# -- statements --------------------------------------------------------------

class Assign(Node):
    def __init__(self, target, expr, line=None):
        super().__init__(line)
        self.target = target
        self.expr = expr


class Print(Node):
    def __init__(self, items, line=None):
        super().__init__(line)
        self.items = items  # [(expr or None, separator)]


class If(Node):
    def __init__(self, cond, then_body, else_body, line=None):
        super().__init__(line)
        self.cond = cond
        self.then_body = then_body
        self.else_body = else_body


class Goto(Node):
    def __init__(self, target, line=None):
        super().__init__(line)
        self.target = target


class Gosub(Node):
    def __init__(self, target, line=None):
        super().__init__(line)
        self.target = target


class Return(Node):
    pass


class OnJump(Node):
    def __init__(self, expr, kind, targets, line=None):
        super().__init__(line)
        self.expr = expr
        self.kind = kind
        self.targets = targets


class For(Node):
    def __init__(self, var, start, limit, step, line=None):
        super().__init__(line)
        self.var = var
        self.start = start
        self.limit = limit
        self.step = step


class Next(Node):
    def __init__(self, vars, line=None):
        super().__init__(line)
        self.vars = vars


class Dim(Node):
    def __init__(self, decls, line=None):
        super().__init__(line)
        self.decls = decls


class Data(Node):
    def __init__(self, items, line=None):
        super().__init__(line)
        self.items = items


class Read(Node):
    def __init__(self, targets, line=None):
        super().__init__(line)
        self.targets = targets


class Restore(Node):
    def __init__(self, target, line=None):
        super().__init__(line)
        self.target = target


class End(Node):
    pass


class Cls(Node):
    pass


class Poke(Node):
    def __init__(self, address, value, line=None):
        super().__init__(line)
        self.address = address
        self.value = value


class DefFn(Node):
    def __init__(self, name, params, expr, line=None):
        super().__init__(line)
        self.name = name
        self.params = params
        self.expr = expr


class Input(Node):
    def __init__(self, prompt, targets, line=None):
        super().__init__(line)
        self.prompt = prompt
        self.targets = targets


class Get(Node):
    def __init__(self, target, line=None):
        super().__init__(line)
        self.target = target


class Hires(Node):
    pass


class Sound(Node):
    def __init__(self, channel, period, duration, line=None):
        super().__init__(line)
        self.channel = channel
        self.period = period
        self.duration = duration


class Play(Node):
    def __init__(self, music, line=None):
        super().__init__(line)
        self.music = music


class Plot(Node):
    def __init__(self, x, y, line=None):
        super().__init__(line)
        self.x = x
        self.y = y


class Draw(Node):
    def __init__(self, x, y, line=None):
        super().__init__(line)
        self.x = x
        self.y = y


class Circle(Node):
    def __init__(self, radius, line=None):
        super().__init__(line)
        self.radius = radius


class Nop(Node):
    pass


class Line:
    def __init__(self, number, statements):
        self.number = number
        self.statements = statements


class Program:
    def __init__(self, lines):
        self.lines = lines


COMPARISONS = {"=", "<>", "<=", ">=", "<", ">"}


class Parser:
    def __init__(self, lines):
        self.raw_lines = lines
        self.tokens = []
        self.pos = 0
        self.number = None

    def parse(self):
        program = []
        seen = set()
        for number, tokens in self.raw_lines:
            if not 0 <= number <= 63999:
                raise BasicError("line number out of range", number)
            if number in seen:
                raise BasicError("duplicate line number", number)
            seen.add(number)
            self.tokens = tokens
            self.pos = 0
            self.number = number
            statements = self.parse_block(top=True)
            program.append(Line(number, statements))
        if not program:
            raise BasicError("empty program")
        return Program(program)

    # -- token helpers ---------------------------------------------------

    def at_end(self):
        return self.pos >= len(self.tokens)

    def peek(self, offset=0):
        index = self.pos + offset
        if index >= len(self.tokens):
            return None
        return self.tokens[index]

    def peek_kw(self, word):
        token = self.peek()
        return token is not None and token.kind == "keyword" and token.value == word

    def peek_op(self, value):
        token = self.peek()
        return token is not None and token.kind == "op" and token.value == value

    def peek_punct(self, value):
        token = self.peek()
        return token is not None and token.kind == "punct" and token.value == value

    def take(self):
        token = self.peek()
        if token is None:
            raise BasicError("unexpected end of line", self.number)
        self.pos += 1
        return token

    def accept_kw(self, word):
        if self.peek_kw(word):
            self.pos += 1
            return True
        return False

    def accept_punct(self, value):
        if self.peek_punct(value):
            self.pos += 1
            return True
        return False

    def expect_kw(self, word):
        if not self.accept_kw(word):
            raise BasicError("expected %s" % word, self.number)

    def expect_punct(self, value):
        if not self.accept_punct(value):
            raise BasicError("expected %r" % value, self.number)

    # -- statements ------------------------------------------------------

    def parse_block(self, top=False):
        statements = []
        while True:
            while self.accept_punct(":"):
                pass
            if self.at_end():
                break
            if self.peek_kw("ELSE"):
                break
            statements.append(self.parse_statement())
            if self.at_end():
                break
            if self.peek_punct(":"):
                continue
            if self.peek_kw("ELSE"):
                break
            token = self.peek()
            raise BasicError("unexpected %r" % (token.value,), self.number)
        return statements

    def parse_statement(self):
        token = self.peek()
        if token is None:
            raise BasicError("expected a statement", self.number)
        if token.kind == "keyword":
            word = token.value
            handler = getattr(self, "stmt_" + word.replace("$", "_str"), None)
            if handler is not None:
                return handler()
            if word in ("INK", "PAPER", "LOAD", "SAVE",
                        "CLOAD", "CSAVE", "NEW", "RUN", "LIST", "CONT", "TRON",
                        "TROFF", "SHOOT", "ZAP", "FILL", "WAIT", "CALL"):
                raise BasicError("%s is not supported by this compiler" % word,
                                 self.number)
        if token.kind == "ident":
            self.pos += 1
            target = self.parse_lvalue_tail(token.value)
            if not self.peek_op("="):
                raise BasicError("expected '=' in assignment", self.number)
            self.pos += 1
            return Assign(target, self.parse_expr(), self.number)
        raise BasicError("cannot start a statement with %r" % (token.value,),
                         self.number)

    def parse_lvalue(self):
        token = self.take()
        if token.kind != "ident":
            raise BasicError("expected a variable name", self.number)
        return self.parse_lvalue_tail(token.value)

    def parse_lvalue_tail(self, name):
        if self.accept_punct("("):
            indices = [self.parse_expr()]
            while self.accept_punct(","):
                indices.append(self.parse_expr())
            self.expect_punct(")")
            return ArrayRef(name, indices, self.number)
        return VarRef(name, self.number)

    def stmt_LET(self):
        self.pos += 1
        target = self.parse_lvalue()
        if not self.peek_op("="):
            raise BasicError("expected '=' after LET variable", self.number)
        self.pos += 1
        return Assign(target, self.parse_expr(), self.number)

    def stmt_PRINT(self):
        self.pos += 1
        items = []
        if self.at_end() or self.peek_punct(":") or self.peek_kw("ELSE"):
            return Print(items, self.number)
        while True:
            expr = self.parse_expr()
            separator = None
            if self.peek_punct(";"):
                separator = ";"
                self.pos += 1
            elif self.peek_punct(","):
                separator = ","
                self.pos += 1
            items.append((expr, separator))
            if separator is None:
                break
            if self.at_end() or self.peek_punct(":") or self.peek_kw("ELSE"):
                break
        return Print(items, self.number)

    def stmt_IF(self):
        self.pos += 1
        cond = self.parse_expr()
        if self.accept_kw("GOTO"):
            target = self.parse_line_number()
            return If(cond, [Goto(target, self.number)], [], self.number)
        self.expect_kw("THEN")
        if self.peek() is not None and self.peek().kind == "number":
            then_body = [Goto(self.parse_line_number(), self.number)]
        else:
            then_body = self.parse_block()
        else_body = []
        if self.accept_kw("ELSE"):
            if self.peek() is not None and self.peek().kind == "number":
                else_body = [Goto(self.parse_line_number(), self.number)]
            else:
                else_body = self.parse_block()
        return If(cond, then_body, else_body, self.number)

    def parse_line_number(self):
        token = self.take()
        if token.kind != "number":
            raise BasicError("expected a line number", self.number)
        try:
            return int(token.value)
        except ValueError:
            raise BasicError("line numbers must be whole numbers", self.number)

    def stmt_GOTO(self):
        self.pos += 1
        return Goto(self.parse_line_number(), self.number)

    def stmt_GOSUB(self):
        self.pos += 1
        return Gosub(self.parse_line_number(), self.number)

    def stmt_RETURN(self):
        self.pos += 1
        return Return(self.number)

    def stmt_ON(self):
        self.pos += 1
        expr = self.parse_expr()
        if self.accept_kw("GOTO"):
            kind = "GOTO"
        elif self.accept_kw("GOSUB"):
            kind = "GOSUB"
        else:
            raise BasicError("expected GOTO or GOSUB after ON", self.number)
        targets = [self.parse_line_number()]
        while self.accept_punct(","):
            targets.append(self.parse_line_number())
        return OnJump(expr, kind, targets, self.number)

    def stmt_FOR(self):
        self.pos += 1
        var = self.parse_lvalue()
        if not isinstance(var, VarRef) or var.is_string:
            raise BasicError("FOR needs a numeric variable", self.number)
        if not self.peek_op("="):
            raise BasicError("expected '=' after FOR variable", self.number)
        self.pos += 1
        start = self.parse_expr()
        self.expect_kw("TO")
        limit = self.parse_expr()
        step = None
        if self.accept_kw("STEP"):
            step = self.parse_expr()
        return For(var.name, start, limit, step, self.number)

    def stmt_NEXT(self):
        self.pos += 1
        names = []
        if self.peek() is not None and self.peek().kind == "ident":
            names.append(self.take().value)
            while self.accept_punct(","):
                token = self.take()
                if token.kind != "ident":
                    raise BasicError("expected a variable after NEXT", self.number)
                names.append(token.value)
        return Next(names, self.number)

    def stmt_DIM(self):
        self.pos += 1
        decls = []
        while True:
            token = self.take()
            if token.kind != "ident":
                raise BasicError("expected an array name", self.number)
            self.expect_punct("(")
            dims = [self.parse_expr()]
            while self.accept_punct(","):
                dims.append(self.parse_expr())
            self.expect_punct(")")
            decls.append((token.value, dims))
            if not self.accept_punct(","):
                break
        return Dim(decls, self.number)

    def stmt_DATA(self):
        self.pos += 1
        items = []
        while True:
            token = self.peek()
            if token is None:
                break
            if token.kind == "number":
                self.pos += 1
                items.append(("number", float(token.value)))
            elif token.kind == "string":
                self.pos += 1
                items.append(("string", token.value))
            elif token.kind == "ident":
                self.pos += 1
                items.append(("string", token.value))
            else:
                raise BasicError("unsupported DATA item %r" % (token.value,),
                                 self.number)
            if not self.accept_punct(","):
                break
        return Data(items, self.number)

    def stmt_READ(self):
        self.pos += 1
        targets = [self.parse_lvalue()]
        while self.accept_punct(","):
            targets.append(self.parse_lvalue())
        return Read(targets, self.number)

    def stmt_RESTORE(self):
        self.pos += 1
        target = None
        if self.peek() is not None and self.peek().kind == "number":
            target = self.parse_line_number()
        return Restore(target, self.number)

    def stmt_REM(self):
        self.pos = len(self.tokens)
        return Nop(self.number)

    def stmt_END(self):
        self.pos += 1
        return End(self.number)

    def stmt_STOP(self):
        self.pos += 1
        return End(self.number)

    def stmt_CLS(self):
        self.pos += 1
        return Cls(self.number)

    def stmt_TEXT(self):
        self.pos += 1
        return Cls(self.number)

    def stmt_POKE(self):
        self.pos += 1
        address = self.parse_expr()
        if not self.accept_punct(","):
            raise BasicError("POKE needs an address and a value", self.number)
        value = self.parse_expr()
        return Poke(address, value, self.number)

    def stmt_INPUT(self):
        self.pos += 1
        prompt = None
        token = self.peek()
        if token is not None and token.kind == "string":
            prompt = self.take().value
            if not (self.accept_punct(";") or self.accept_punct(",")):
                raise BasicError("expected ';' after the INPUT prompt", self.number)
        targets = []
        while True:
            target = self.parse_lvalue()
            if not isinstance(target, VarRef):
                raise BasicError("INPUT only supports simple variables",
                                 self.number)
            targets.append(target)
            if not self.accept_punct(","):
                break
        if not targets:
            raise BasicError("INPUT needs a variable", self.number)
        return Input(prompt, targets, self.number)

    def stmt_GET(self):
        self.pos += 1
        target = self.parse_lvalue()
        if not target.name.endswith("$"):
            raise BasicError("GET needs a string variable", self.number)
        return Get(target, self.number)

    def stmt_HIRES(self):
        self.pos += 1
        return Hires(self.number)

    def stmt_SOUND(self):
        self.pos += 1
        args = [self.parse_expr()]
        while self.accept_punct(","):
            args.append(self.parse_expr())
        if len(args) != 3:
            raise BasicError("SOUND needs channel, period and duration",
                             self.number)
        return Sound(args[0], args[1], args[2], self.number)

    def stmt_PLAY(self):
        self.pos += 1
        return Play(self.parse_expr(), self.number)

    def stmt_PLOT(self):
        self.pos += 1
        x = self.parse_expr()
        if not self.accept_punct(","):
            raise BasicError("PLOT needs an X and a Y coordinate", self.number)
        return Plot(x, self.parse_expr(), self.number)

    def stmt_DRAW(self):
        self.pos += 1
        x = self.parse_expr()
        if not self.accept_punct(","):
            raise BasicError("DRAW needs an X and a Y coordinate", self.number)
        return Draw(x, self.parse_expr(), self.number)

    def stmt_CIRCLE(self):
        self.pos += 1
        return Circle(self.parse_expr(), self.number)

    def stmt_DEF(self):
        self.pos += 1
        self.expect_kw("FN")
        name = self.take()
        if name.kind != "ident":
            raise BasicError("expected a function name after DEF FN", self.number)
        params = []
        if self.accept_punct("("):
            while True:
                token = self.take()
                if token.kind != "ident":
                    raise BasicError("expected a parameter name", self.number)
                params.append(token.value)
                if not self.accept_punct(","):
                    break
            self.expect_punct(")")
        if not self.peek_op("="):
            raise BasicError("expected '=' in DEF FN", self.number)
        self.pos += 1
        return DefFn(name.value, params, self.parse_expr(), self.number)

    # -- expressions -----------------------------------------------------

    def parse_expr(self):
        return self.parse_or()

    def parse_or(self):
        left = self.parse_and()
        while self.accept_kw("OR"):
            left = BinOp("OR", left, self.parse_and(), self.number)
        return left

    def parse_and(self):
        left = self.parse_not()
        while self.accept_kw("AND"):
            left = BinOp("AND", left, self.parse_not(), self.number)
        return left

    def parse_not(self):
        if self.accept_kw("NOT"):
            return UnOp("NOT", self.parse_not(), self.number)
        return self.parse_relation()

    def parse_relation(self):
        left = self.parse_add()
        token = self.peek()
        if token is not None and token.kind == "op" and token.value in COMPARISONS:
            self.pos += 1
            return BinOp(token.value, left, self.parse_add(), self.number)
        return left

    def parse_add(self):
        left = self.parse_mul()
        while self.peek() is not None and self.peek().kind == "op" \
                and self.peek().value in ("+", "-"):
            op = self.take().value
            left = BinOp(op, left, self.parse_mul(), self.number)
        return left

    def parse_mul(self):
        left = self.parse_pow()
        while True:
            token = self.peek()
            if token is None:
                break
            if token.kind == "op" and token.value in ("*", "/"):
                self.pos += 1
                left = BinOp(token.value, left, self.parse_pow(), self.number)
            elif token.kind == "keyword" and token.value == "MOD":
                self.pos += 1
                left = BinOp("MOD", left, self.parse_pow(), self.number)
            else:
                break
        return left

    def parse_pow(self):
        left = self.parse_unary()
        while self.peek() is not None and self.peek().kind == "op" \
                and self.peek().value == "^":
            self.pos += 1
            left = BinOp("^", left, self.parse_unary(), self.number)
        return left

    def parse_unary(self):
        token = self.peek()
        if token is not None and token.kind == "op" and token.value in ("+", "-"):
            self.pos += 1
            return UnOp(token.value, self.parse_unary(), self.number)
        return self.parse_atom()

    def parse_atom(self):
        token = self.take()
        if token.kind == "number":
            return Number(float(token.value), self.number)
        if token.kind == "string":
            return StringLit(token.value, self.number)
        if token.kind == "punct" and token.value == "(":
            expr = self.parse_expr()
            self.expect_punct(")")
            return expr
        if token.kind == "keyword" and token.value == "FN":
            name = self.take()
            if name.kind != "ident":
                raise BasicError("expected a function name after FN", self.number)
            self.expect_punct("(")
            args = []
            if not self.peek_punct(")"):
                args.append(self.parse_expr())
                while self.accept_punct(","):
                    args.append(self.parse_expr())
            self.expect_punct(")")
            return FNCall(name.value, args, self.number)
        if token.kind == "keyword" and token.value in FUNCTION_KEYWORDS:
            name = token.value
            if name in ("PI", "KEY$"):
                return FuncCall(name, [], self.number)
            self.expect_punct("(")
            args = []
            if not self.peek_punct(")"):
                args.append(self.parse_expr())
                while self.accept_punct(","):
                    args.append(self.parse_expr())
            self.expect_punct(")")
            return FuncCall(name, args, self.number)
        if token.kind == "ident":
            if self.accept_punct("("):
                indices = [self.parse_expr()]
                while self.accept_punct(","):
                    indices.append(self.parse_expr())
                self.expect_punct(")")
                return ArrayRef(token.value, indices, self.number)
            return VarRef(token.value, self.number)
        raise BasicError("expected an expression, found %r" % (token.value,),
                         self.number)


def parse(lines):
    return Parser(lines).parse()
