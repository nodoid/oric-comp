"""6502 code generation for the supported Oric BASIC subset.

Design notes
------------
* Numeric expressions are evaluated into the runtime accumulator ``rt_ra``;
  nested binary operators spill the left operand into fixed temporaries
  ``rt_t0``..``rt_t7``.  No interpreter-style runtime stack is needed.
* Strings live in a bump allocated heap; ``rt_sa``/``rt_sb`` hold pointers.
* FOR/NEXT bookkeeping lives on a runtime stack so that GOTO out of a loop
  cannot corrupt the CPU stack.  GOSUB/RETURN use their own stack for the same
  reason (the generated code jumps instead of using JSR).
* Arrays are allocated statically; DIM must use constant subscripts.
"""

from __future__ import annotations

import os

from .lexer import BasicError
from .parser import (
    ArrayRef, Assign, BinOp, Circle, Cls, Data, DefFn, Dim, Draw, End, FNCall,
    For, FuncCall, Get, Gosub, Goto, Hires, If, Input, Next, Nop, Number,
    OnJump, Play, Plot, Poke, Print, Read, Restore, Return, Sound, StringLit,
    UnOp, VarRef,
)

RUNTIME_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                            "runtime.asm")
ORG = 0x0500

STRING_FUNCS = {"CHR$", "STR$", "LEFT$", "MID$", "RIGHT$", "KEY$"}

# PLAY: note names to semitones above C, and length digits to ticks (1/50 s).
NOTE_SEMITONES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}
NOTE_LENGTHS = {1: 16, 2: 8, 3: 6, 4: 4, 5: 3, 6: 2, 7: 2, 8: 1}


def parse_music(text, line=None):
    """Turn a PLAY string into [(period or None for a rest, ticks)].

    Accepts notes A-G with an optional #, + or - suffix, a length digit 1-8
    (default 4), R for a rest and O1-O6 for the octave (default 4).
    """
    music = text.upper().replace(" ", "")
    notes = []
    octave = 4
    length = 4
    index = 0
    while index < len(music):
        char = music[index]
        if char == "O":
            index += 1
            if index >= len(music) or not music[index].isdigit():
                raise BasicError("PLAY needs an octave digit after O", line)
            octave = int(music[index])
            if not 1 <= octave <= 6:
                raise BasicError("PLAY octave must be 1 to 6", line)
            index += 1
            continue
        if char != "R" and char not in NOTE_SEMITONES:
            raise BasicError(
                "PLAY only understands notes A-G, R, O<octave> and lengths 1-8",
                line)
        semitone = NOTE_SEMITONES.get(char, 0)
        index += 1
        if index < len(music) and music[index] in "#+-":
            if char == "R":
                raise BasicError("PLAY cannot sharpen a rest", line)
            semitone += 1 if music[index] in "#+" else -1
            index += 1
        if index < len(music) and music[index].isdigit():
            length = int(music[index])
            if length not in NOTE_LENGTHS:
                raise BasicError("PLAY lengths run from 1 to 8", line)
            index += 1
        ticks = NOTE_LENGTHS[length]
        if char == "R":
            notes.append((None, ticks))
            continue
        frequency = 440.0 * 2.0 ** ((octave - 4) + (semitone - 9) / 12.0)
        period = int(round(62500.0 / frequency))
        notes.append((max(1, min(4095, period)), ticks))
    return notes


def fixed(value):
    """Convert a Python number to a signed 16.16 fixed point word."""
    result = int(round(value * 65536.0))
    if result > 0x7FFFFFFF:
        result -= 0x100000000
    if result < -0x80000000 or result > 0x7FFFFFFF:
        raise ValueError("number out of range")
    return result & 0xFFFFFFFF


def bytes_of(value):
    return [(value >> (8 * index)) & 0xFF for index in range(4)]


class CodeGen:
    def __init__(self, program):
        self.program = program
        self.text = []
        self.counter = 0
        self.scalars = {}       # basic name -> asm label
        self.arrays = {}        # basic name -> [dims]
        self.literals = {}      # text -> label
        self.data_items = []    # (line, kind, value/label)
        self.data_lines = []    # (line, label)
        self.functions = {}     # name -> DefFn
        self.for_stack = []     # [(end label, variable)]
        self.param_map = {}
        self.param_vars = []
        self.line_labels = {line.number: "L_%d" % line.number
                            for line in program.lines}
        self.jumps = []         # (target, source line)
        self.depth = 0

    # -- emission helpers -------------------------------------------------

    def emit(self, line):
        self.text.append("        " + line)

    def raw(self, line):
        self.text.append(line)

    def label(self, name):
        self.text.append(name + ":")

    def new_label(self, prefix="CG"):
        self.counter += 1
        return "%s_%d" % (prefix, self.counter)

    def copy_mem(self, source, dest, count):
        for index in range(count):
            self.emit("lda %s+%d" % (source, index))
            self.emit("sta %s+%d" % (dest, index))

    def load_fp(self, value):
        try:
            word = fixed(value)
        except ValueError:
            raise BasicError("number %r is outside the 16.16 range" % value)
        for index, byte in enumerate(bytes_of(word)):
            self.emit("lda #$%02X" % byte)
            self.emit("sta rt_ra+%d" % index)

    def set_bool(self, comparison):
        true_label = self.new_label("BT")
        set_label = self.new_label("BS")
        self.emit("cmp #%d" % comparison)
        self.emit("bne %s" % true_label)
        self.emit("lda #1")
        self.emit("jmp %s" % set_label)
        self.label(true_label)
        self.emit("lda #0")
        self.label(set_label)
        self.emit("jsr rt_set_bool")

    # -- symbols ----------------------------------------------------------

    @staticmethod
    def label_for(name):
        base = name.upper().replace("$", "_s").replace("%", "_i")
        return base

    def scalar(self, name):
        if name not in self.scalars:
            label = "v_" + self.label_for(name)
            self.scalars[name] = label
        return self.scalars[name]

    def array(self, name):
        if name not in self.arrays:
            self.arrays[name] = [10]
        return self.arrays[name]

    def literal(self, value):
        if value not in self.literals:
            label = "s_%d" % len(self.literals)
            self.literals[value] = label
        return self.literals[value]

    def is_string(self, node):
        if isinstance(node, StringLit):
            return True
        if isinstance(node, (VarRef, ArrayRef)):
            return node.name.endswith("$")
        if isinstance(node, BinOp) and node.op == "+":
            return self.is_string(node.left) or self.is_string(node.right)
        if isinstance(node, FuncCall):
            return node.name in STRING_FUNCS
        return False

    # -- expression code --------------------------------------------------

    def gen_num(self, node, depth=0):
        if depth > 7:
            raise BasicError("expression nested too deeply", getattr(node, "line", None))
        self.depth = max(self.depth, depth)

        if isinstance(node, Number):
            self.load_fp(node.value)
            return
        if isinstance(node, VarRef):
            if node.name.endswith("$"):
                raise BasicError("string variable used as a number", node.line)
            label = self.param_map.get(node.name.upper())
            if label is None:
                label = self.scalar(node.name)
            self.copy_mem(label, "rt_ra", 4)
            return
        if isinstance(node, ArrayRef):
            if node.name.endswith("$"):
                raise BasicError("string array used as a number", node.line)
            self.gen_array_address(node, depth)
            for index in range(4):
                self.emit("ldy #%d" % index)
                self.emit("lda (rt_ptr),y")
                self.emit("sta rt_ra+%d" % index)
            return
        if isinstance(node, UnOp):
            if node.op == "-":
                self.gen_num(node.operand, depth)
                self.emit("jsr rt_neg_ra")
            elif node.op == "+":
                self.gen_num(node.operand, depth)
            else:  # NOT
                self.gen_num(node.operand, depth)
                self.emit("jsr rt_fp_to_int")
                self.emit("jsr rt_not")
                self.emit("jsr rt_int_to_fp")
            return
        if isinstance(node, FNCall):
            fn = self.functions.get(node.name.upper())
            if fn is None:
                raise BasicError("DEF FN %s was not defined" % node.name,
                                 node.line)
            if len(node.args) != len(fn.params):
                raise BasicError("FN %s takes %d arguments" %
                                 (node.name, len(fn.params)), node.line)
            for param, arg in zip(fn.params, node.args):
                self.gen_num(arg, depth)
                self.copy_mem("rt_ra", self.param_label(fn.name, param), 4)
            self.emit("jsr FN_%s" % self.label_for(fn.name))
            return
        if isinstance(node, BinOp):
            self.gen_binop(node, depth)
            return
        if isinstance(node, FuncCall):
            self.gen_num_func(node, depth)
            return
        raise BasicError("unsupported numeric expression", getattr(node, "line", None))

    def gen_binop(self, node, depth):
        op = node.op
        if op in ("=", "<>", "<", ">", "<=", ">="):
            self.gen_comparison(node, depth)
            return
        if op in ("AND", "OR"):
            self.gen_num(node.left, depth)
            self.emit("jsr rt_fp_to_int")
            self.copy_mem("rt_ia", "rt_t%d" % depth, 2)
            self.gen_num(node.right, depth + 1)
            self.emit("jsr rt_fp_to_int")
            self.copy_mem("rt_ia", "rt_ia2", 2)
            self.copy_mem("rt_t%d" % depth, "rt_ia", 2)
            self.emit("jsr rt_%s" % op.lower())
            self.emit("jsr rt_int_to_fp")
            return

        self.gen_num(node.left, depth)
        self.copy_mem("rt_ra", "rt_t%d" % depth, 4)
        if op == "^":
            self.gen_num(node.right, depth + 1)
            self.emit("jsr rt_fp_to_int")
            self.copy_mem("rt_t%d" % depth, "rt_ra", 4)
            self.emit("jsr rt_fp_pow")
            return
        self.gen_num(node.right, depth + 1)
        self.copy_mem("rt_ra", "rt_rb", 4)
        self.copy_mem("rt_t%d" % depth, "rt_ra", 4)
        routine = {"+": "rt_fp_add", "-": "rt_fp_sub", "*": "rt_fp_mul",
                   "/": "rt_fp_div", "MOD": "rt_fp_mod"}.get(op)
        if routine is None:
            raise BasicError("unknown operator %s" % op, node.line)
        self.emit("jsr " + routine)

    def gen_comparison(self, node, depth):
        if self.is_string(node.left) or self.is_string(node.right):
            if not (self.is_string(node.left) and self.is_string(node.right)):
                raise BasicError("cannot compare a string with a number",
                                 node.line)
            self.gen_str(node.left, depth)
            self.copy_mem("rt_sa", "rt_st%d" % depth, 2)
            self.gen_str(node.right, depth + 1)
            self.copy_mem("rt_sa", "rt_sb", 2)
            self.copy_mem("rt_st%d" % depth, "rt_sa", 2)
            self.emit("jsr rt_str_cmp")
        else:
            self.gen_num(node.left, depth)
            self.copy_mem("rt_ra", "rt_t%d" % depth, 4)
            self.gen_num(node.right, depth + 1)
            self.copy_mem("rt_ra", "rt_rb", 4)
            self.copy_mem("rt_t%d" % depth, "rt_ra", 4)
            self.emit("jsr rt_fp_cmp")
        comparison = {"=": 1, "<>": 1, "<": 0, ">": 2, "<=": 2, ">=": 0}[node.op]
        if node.op in ("<>", "<=", ">="):
            true_label = self.new_label("BT")
            self.emit("cmp #%d" % comparison)
            self.emit("bne %s" % true_label)
            self.emit("lda #0")
            self.emit("jsr rt_set_bool")
            done = self.new_label("BD")
            self.emit("jmp %s" % done)
            self.label(true_label)
            self.emit("lda #1")
            self.emit("jsr rt_set_bool")
            self.label(done)
        else:
            self.set_bool(comparison)

    def gen_num_func(self, node, depth):
        name = node.name
        args = node.args
        if name in ("ABS", "SGN", "INT", "SQR", "RND", "PEEK"):
            if name in ("RND",):
                if args:
                    self.gen_num(args[0], depth)
            else:
                if len(args) != 1:
                    raise BasicError("%s() needs one argument" % name, node.line)
                self.gen_num(args[0], depth)
            routine = {"ABS": "rt_abs_ra", "SGN": "rt_fp_sgn", "INT": "rt_fp_int",
                       "SQR": "rt_fp_sqr", "RND": "rt_rnd", "PEEK": "rt_peek"}[name]
            if name == "PEEK":
                self.emit("jsr rt_fp_to_int")
            self.emit("jsr " + routine)
            return
        if name in ("LEN", "ASC", "VAL"):
            if len(args) != 1 or not self.is_string(args[0]):
                raise BasicError("%s$() needs a string argument" % name, node.line)
            self.gen_str(args[0], depth)
            self.emit("jsr rt_str_%s" % name.lower())
            return
        raise BasicError("%s() is not supported by this compiler" % name, node.line)

    def gen_str(self, node, depth=0):
        if isinstance(node, StringLit):
            label = self.literal(node.value)
            self.emit("lda #<%s" % label)
            self.emit("sta rt_sa")
            self.emit("lda #>%s" % label)
            self.emit("sta rt_sa+1")
            return
        if isinstance(node, VarRef):
            if not node.name.endswith("$"):
                raise BasicError("numeric variable used as a string", node.line)
            self.copy_mem(self.scalar(node.name), "rt_sa", 2)
            return
        if isinstance(node, ArrayRef):
            if not node.name.endswith("$"):
                raise BasicError("numeric array used as a string", node.line)
            self.gen_array_address(node, depth)
            self.emit("ldy #0")
            self.emit("lda (rt_ptr),y")
            self.emit("sta rt_sa")
            self.emit("iny")
            self.emit("lda (rt_ptr),y")
            self.emit("sta rt_sa+1")
            return
        if isinstance(node, BinOp) and node.op == "+":
            if not (self.is_string(node.left) and self.is_string(node.right)):
                raise BasicError("cannot mix strings and numbers with +",
                                 node.line)
            self.gen_str(node.left, depth)
            self.copy_mem("rt_sa", "rt_st%d" % depth, 2)
            self.gen_str(node.right, depth + 1)
            self.copy_mem("rt_st%d" % depth, "rt_sb", 2)
            self.emit("jsr rt_concat")
            return
        if isinstance(node, FuncCall):
            name = node.name
            args = node.args
            if name == "CHR$":
                if len(args) != 1:
                    raise BasicError("CHR$ needs one argument", node.line)
                self.gen_num(args[0], depth)
                self.emit("jsr rt_str_chr")
                return
            if name == "KEY$":
                if args:
                    raise BasicError("KEY$ takes no arguments", node.line)
                self.emit("jsr rt_key_str")
                return
            if name == "STR$":
                if len(args) != 1:
                    raise BasicError("STR$ needs one argument", node.line)
                self.gen_num(args[0], depth)
                self.emit("jsr rt_str_str")
                return
            if name in ("LEFT$", "RIGHT$"):
                if len(args) != 2:
                    raise BasicError("%s needs two arguments" % name, node.line)
                if not self.is_string(args[0]):
                    raise BasicError("%s needs a string first argument" % name,
                                     node.line)
                self.gen_str(args[0], depth)
                self.copy_mem("rt_sa", "rt_st%d" % depth, 2)
                self.gen_num(args[1], depth + 1)
                self.emit("jsr rt_fp_to_int")
                self.copy_mem("rt_st%d" % depth, "rt_sa", 2)
                self.emit("jsr rt_str_%s" % name.lower().rstrip("$"))
                return
            if name == "MID$":
                if len(args) not in (2, 3):
                    raise BasicError("MID$ needs two or three arguments",
                                     node.line)
                if not self.is_string(args[0]):
                    raise BasicError("MID$ needs a string first argument",
                                     node.line)
                self.gen_str(args[0], depth)
                self.copy_mem("rt_sa", "rt_st%d" % depth, 2)
                self.gen_num(args[1], depth + 1)
                self.emit("jsr rt_fp_to_int")
                self.copy_mem("rt_ia", "rt_t%d" % depth, 2)
                if len(args) == 3:
                    self.gen_num(args[2], depth + 2)
                    self.emit("jsr rt_fp_to_int")
                else:
                    self.emit("lda #$FF")
                    self.emit("sta rt_ia")
                    self.emit("sta rt_ia+1")
                self.copy_mem("rt_ia", "rt_ia2", 2)
                self.copy_mem("rt_t%d" % depth, "rt_ia", 2)
                self.copy_mem("rt_st%d" % depth, "rt_sa", 2)
                self.emit("jsr rt_str_mid")
                return
            raise BasicError("%s is not a string function" % name, node.line)
        raise BasicError("expected a string expression", getattr(node, "line", None))

    # -- arrays -----------------------------------------------------------

    def elem_size(self, node):
        return 2 if node.name.endswith("$") else 4

    def gen_bounds(self, limit):
        bad = self.new_label("AB")
        ok = self.new_label("AO")
        self.emit("lda rt_ia+1")
        self.emit("cmp #>%d" % limit)
        self.emit("bcc %s" % ok)
        self.emit("bne %s" % bad)
        self.emit("lda rt_ia")
        self.emit("cmp #<%d" % limit)
        self.emit("bcc %s" % ok)
        self.label(bad)
        self.emit("jmp rt_err_bs")
        self.label(ok)

    def gen_array_address(self, node, depth=0):
        dims = self.array(node.name)
        if len(node.indices) > 2:
            raise BasicError("only one and two dimensional arrays are supported",
                             node.line)
        if len(dims) != len(node.indices):
            raise BasicError("array %s has %d dimensions" %
                             (node.name, len(dims)), node.line)
        size = self.elem_size(node)
        if len(dims) == 1:
            self.gen_num(node.indices[0], depth)
            self.emit("jsr rt_fp_to_int")
            self.gen_bounds(dims[0] + 1)
        else:
            self.gen_num(node.indices[0], depth)
            self.emit("jsr rt_fp_to_int")
            self.gen_bounds(dims[0] + 1)
            self.copy_mem("rt_ia", "rt_ai", 2)
            self.gen_num(node.indices[1], depth)
            self.emit("jsr rt_fp_to_int")
            self.gen_bounds(dims[1] + 1)
            self.copy_mem("rt_ia", "rt_ai2", 2)
            self.copy_mem("rt_ai", "rt_ia", 2)
            self.emit("lda #<%d" % (dims[1] + 1))
            self.emit("sta rt_ia2")
            self.emit("lda #>%d" % (dims[1] + 1))
            self.emit("sta rt_ia2+1")
            self.emit("jsr rt_mul16")
            self.emit("clc")
            self.emit("lda rt_ia")
            self.emit("adc rt_ai2")
            self.emit("sta rt_ia")
            self.emit("lda rt_ia+1")
            self.emit("adc rt_ai2+1")
            self.emit("sta rt_ia+1")
        shifts = {2: 1, 4: 2}[size]
        for _ in range(shifts):
            self.emit("asl rt_ia")
            self.emit("rol rt_ia+1")
        base = "a_" + self.label_for(node.name)
        self.emit("lda rt_ia")
        self.emit("clc")
        self.emit("adc #<%s" % base)
        self.emit("sta rt_ptr")
        self.emit("lda rt_ia+1")
        self.emit("adc #>%s" % base)
        self.emit("sta rt_ptr+1")

    # -- statements -------------------------------------------------------

    def store_scalar(self, name, count):
        """Store rt_ra (4 bytes) or rt_sa (2 bytes) into a scalar variable."""
        label = self.scalar(name)
        source = "rt_sa" if name.endswith("$") else "rt_ra"
        self.copy_mem(source, label, count)

    def store_pointer(self, count):
        for index in range(count):
            self.emit("ldy #%d" % index)
            source = "rt_sa" if count == 2 else "rt_ra"
            self.emit("lda %s+%d" % (source, index))
            self.emit("sta (rt_ptr),y")

    def statement(self, stmt):
        method = getattr(self, "do_" + stmt.__class__.__name__, None)
        if method is None:
            raise BasicError("cannot compile %s" % stmt.__class__.__name__,
                             getattr(stmt, "line", None))
        method(stmt)

    def do_Nop(self, stmt):
        pass

    def do_Assign(self, stmt):
        target = stmt.target
        if isinstance(target, VarRef):
            if target.name.endswith("$"):
                if not self.is_string(stmt.expr):
                    raise BasicError("cannot assign a number to %s" % target.name,
                                     stmt.line)
                self.gen_str(stmt.expr)
                self.store_scalar(target.name, 2)
            else:
                if self.is_string(stmt.expr):
                    raise BasicError("cannot assign a string to %s" % target.name,
                                     stmt.line)
                self.gen_num(stmt.expr)
                self.store_scalar(target.name, 4)
            return
        # array element
        if target.name.endswith("$"):
            if not self.is_string(stmt.expr):
                raise BasicError("cannot assign a number to %s" % target.name,
                                 stmt.line)
            self.gen_str(stmt.expr)
            self.copy_mem("rt_sa", "rt_scratch2", 2)
            self.gen_array_address(target)
            self.copy_mem("rt_scratch2", "rt_sa", 2)
            self.store_pointer(2)
        else:
            if self.is_string(stmt.expr):
                raise BasicError("cannot assign a string to %s" % target.name,
                                 stmt.line)
            self.gen_num(stmt.expr)
            self.copy_mem("rt_ra", "rt_scratch", 4)
            self.gen_array_address(target)
            self.copy_mem("rt_scratch", "rt_ra", 4)
            self.store_pointer(4)

    def do_Print(self, stmt):
        if not stmt.items:
            self.emit("jsr rt_newline")
            return
        last_separator = None
        for index, (expr, separator) in enumerate(stmt.items):
            last_separator = separator
            if isinstance(expr, FuncCall) and expr.name == "TAB":
                if len(expr.args) != 1:
                    raise BasicError("TAB needs one argument", stmt.line)
                self.gen_num(expr.args[0])
                self.emit("jsr rt_fp_to_int")
                self.emit("jsr rt_print_tab")
            elif isinstance(expr, FuncCall) and expr.name == "SPC":
                if len(expr.args) != 1:
                    raise BasicError("SPC needs one argument", stmt.line)
                self.gen_num(expr.args[0])
                self.emit("jsr rt_fp_to_int")
                self.emit("jsr rt_print_spaces")
            elif self.is_string(expr):
                self.gen_str(expr)
                self.emit("jsr rt_print_str")
            else:
                self.gen_num(expr)
                self.emit("jsr rt_print_num")
            if separator == ",":
                self.emit("jsr rt_print_comma")
        if last_separator is None:
            self.emit("jsr rt_newline")

    def do_If(self, stmt):
        else_label = self.new_label("IE")
        end_label = self.new_label("IX")
        self.gen_num(stmt.cond)
        self.emit("jsr rt_truthy")
        self.emit("cmp #0")
        self.emit("beq %s" % (else_label if stmt.else_body else end_label))
        for inner in stmt.then_body:
            self.statement(inner)
        if stmt.else_body:
            self.emit("jmp %s" % end_label)
            self.label(else_label)
            for inner in stmt.else_body:
                self.statement(inner)
        self.label(end_label)

    def do_Goto(self, stmt):
        self.jumps.append((stmt.target, stmt.line))
        self.emit("jmp L_%d" % stmt.target)

    def do_Gosub(self, stmt):
        self.jumps.append((stmt.target, stmt.line))
        ret = self.new_label("GR")
        self.emit("lda #<%s" % ret)
        self.emit("ldx #>%s" % ret)
        self.emit("jsr rt_gosub_push")
        self.emit("jmp L_%d" % stmt.target)
        self.label(ret)

    def do_Return(self, stmt):
        self.emit("jmp rt_return")

    def do_OnJump(self, stmt):
        out = self.new_label("ONX")
        self.gen_num(stmt.expr)
        self.emit("jsr rt_fp_to_int")
        labels = [self.new_label("ON%d" % index)
                  for index in range(len(stmt.targets))]
        self.emit("lda rt_ia+1")
        self.emit("bne %s" % out)
        self.emit("lda rt_ia")
        self.emit("beq %s" % out)
        for index, target_label in enumerate(labels):
            self.emit("cmp #%d" % (index + 1))
            self.emit("beq %s" % target_label)
        self.emit("jmp %s" % out)
        for target_label, target in zip(labels, stmt.targets):
            self.jumps.append((target, stmt.line))
            self.label(target_label)
            if stmt.kind == "GOSUB":
                ret = self.new_label("GR")
                self.emit("lda #<%s" % ret)
                self.emit("ldx #>%s" % ret)
                self.emit("jsr rt_gosub_push")
                self.emit("jmp L_%d" % target)
                self.label(ret)
                self.emit("jmp %s" % out)
            else:
                self.emit("jmp L_%d" % target)
        self.label(out)

    def do_For(self, stmt):
        var = stmt.var
        self.gen_num(stmt.start)
        self.store_scalar(var, 4)
        self.gen_num(stmt.limit)
        self.copy_mem("rt_ra", "rt_rb", 4)
        if stmt.step is not None:
            self.gen_num(stmt.step)
        else:
            self.load_fp(1.0)
        self.emit("lda #<%s" % self.scalar(var))
        self.emit("sta rt_for_var")
        self.emit("lda #>%s" % self.scalar(var))
        self.emit("sta rt_for_var+1")
        body = self.new_label("FB")
        done = self.new_label("FE")
        self.emit("lda #<%s" % body)
        self.emit("sta rt_for_body")
        self.emit("lda #>%s" % body)
        self.emit("sta rt_for_body+1")
        self.emit("jsr rt_for_push")
        self.emit("jsr rt_for_test")
        self.emit("cmp #1")
        self.emit("beq %s" % done)
        self.label(body)
        self.for_stack.append((done, var))

    def do_Next(self, stmt):
        if not self.for_stack:
            raise BasicError("NEXT without FOR", stmt.line)
        names = stmt.vars or [self.for_stack[-1][1]]
        for name in names:
            if not self.for_stack:
                raise BasicError("too many variables in NEXT", stmt.line)
            done, var = self.for_stack.pop()
            if name.upper() != var.upper():
                raise BasicError("NEXT %s does not match FOR %s" % (name, var),
                                 stmt.line)
            self.emit("jsr rt_for_next")
            self.label(done)

    def do_Dim(self, stmt):
        for name, dims in stmt.decls:
            if len(dims) > 2:
                raise BasicError("only one and two dimensional arrays are supported",
                                 stmt.line)
            values = []
            for dim in dims:
                if not isinstance(dim, Number):
                    raise BasicError("DIM needs constant dimensions", stmt.line)
                value = int(dim.value)
                if value < 0 or value > 255:
                    raise BasicError("array dimension out of range", stmt.line)
                values.append(value)
            if name in self.arrays:
                raise BasicError("array %s already dimensioned" % name, stmt.line)
            self.arrays[name] = values

    def do_Data(self, stmt):
        for kind, value in stmt.items:
            if kind == "number":
                try:
                    word = fixed(value)
                except ValueError:
                    raise BasicError("DATA number out of range", stmt.line)
                self.data_items.append((stmt.line, "num", word))
            else:
                self.data_items.append((stmt.line, "str",
                                        self.literal(value)))
        if stmt.items and (not self.data_lines
                           or self.data_lines[-1][0] != stmt.line):
            label = "D_%d" % stmt.line
            self.data_lines.append((stmt.line, label))

    def do_Read(self, stmt):
        for target in stmt.targets:
            is_str = target.name.endswith("$")
            if is_str:
                self.emit("jsr rt_read_str")
                self.copy_mem("rt_sa", "rt_scratch2", 2)
            else:
                self.emit("jsr rt_read_num")
                self.copy_mem("rt_ra", "rt_scratch", 4)
            if isinstance(target, VarRef):
                if is_str:
                    self.copy_mem("rt_scratch2", "rt_sa", 2)
                    self.store_scalar(target.name, 2)
                else:
                    self.copy_mem("rt_scratch", "rt_ra", 4)
                    self.store_scalar(target.name, 4)
            else:
                self.gen_array_address(target)
                if is_str:
                    self.copy_mem("rt_scratch2", "rt_sa", 2)
                    self.store_pointer(2)
                else:
                    self.copy_mem("rt_scratch", "rt_ra", 4)
                    self.store_pointer(4)

    def do_Restore(self, stmt):
        if stmt.target is None:
            self.emit("lda #<data_table")
            self.emit("sta rt_data_ptr")
            self.emit("lda #>data_table")
            self.emit("sta rt_data_ptr+1")
        else:
            self.load_fp(float(stmt.target))
            self.emit("jsr rt_fp_to_int")
            self.emit("jsr rt_restore_line")

    def do_End(self, stmt):
        self.emit("jmp rt_halt")

    def do_Cls(self, stmt):
        self.emit("jsr rt_cls")

    def do_Input(self, stmt):
        if stmt.prompt is not None:
            self.gen_str(StringLit(stmt.prompt, stmt.line))
            self.emit("jsr rt_input_prompt")
        else:
            self.emit("jsr rt_input_question")
        for index, target in enumerate(stmt.targets):
            if index:
                self.emit("jsr rt_input_question")
            if target.name.endswith("$"):
                self.emit("jsr rt_input_str")
                self.store_scalar(target.name, 2)
            else:
                self.emit("jsr rt_input_num")
                self.store_scalar(target.name, 4)

    def do_Get(self, stmt):
        self.emit("jsr rt_get_char")
        self.store_scalar(stmt.target.name, 2)

    def do_Hires(self, stmt):
        self.emit("jsr rt_hires")

    def do_Sound(self, stmt):
        self.gen_num(stmt.channel)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_snd_ch", 2)
        self.gen_num(stmt.period)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_snd_per", 2)
        self.gen_num(stmt.duration)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_snd_dur", 2)
        self.emit("jsr rt_sound")

    def do_Play(self, stmt):
        if not isinstance(stmt.music, StringLit):
            raise BasicError("PLAY needs a string literal in this compiler",
                             stmt.line)
        for period, ticks in parse_music(stmt.music.value, stmt.line):
            self.emit("lda #%d" % (3 if period is None else 0))
            self.emit("sta rt_snd_ch")
            self.emit("lda #0")
            self.emit("sta rt_snd_ch+1")
            if period is not None:
                self.emit("lda #%d" % (period & 0xFF))
                self.emit("sta rt_snd_per")
                self.emit("lda #%d" % (period >> 8))
                self.emit("sta rt_snd_per+1")
            self.emit("lda #%d" % ticks)
            self.emit("sta rt_snd_dur")
            self.emit("lda #0")
            self.emit("sta rt_snd_dur+1")
            self.emit("jsr rt_sound")

    def do_Plot(self, stmt):
        self.gen_plot_args(stmt.x, stmt.y)
        self.emit("jsr rt_plot")

    def do_Draw(self, stmt):
        self.gen_plot_args(stmt.x, stmt.y)
        self.emit("jsr rt_draw")

    def do_Circle(self, stmt):
        self.gen_num(stmt.radius)
        self.emit("jsr rt_fp_to_int")
        self.emit("jsr rt_circle")

    def gen_plot_args(self, x, y):
        self.gen_num(x)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_ai", 2)
        self.gen_num(y)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_ia2", 2)
        self.copy_mem("rt_ai", "rt_ia", 2)

    def do_Poke(self, stmt):
        self.gen_num(stmt.address)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_ai", 2)
        self.gen_num(stmt.value)
        self.emit("jsr rt_fp_to_int")
        self.copy_mem("rt_ia", "rt_ia2", 2)
        self.copy_mem("rt_ai", "rt_ia", 2)
        self.emit("jsr rt_poke")

    def do_DefFn(self, stmt):
        name = stmt.name.upper()
        if name in self.functions:
            raise BasicError("DEF FN %s defined twice" % name, stmt.line)
        seen = set()
        for param in stmt.params:
            if param.upper() in seen:
                raise BasicError("duplicate parameter %s" % param, stmt.line)
            seen.add(param.upper())
            label = self.param_label(name, param)
            if label not in self.param_vars:
                self.param_vars.append(label)
        self.functions[name] = stmt

    # -- function bodies --------------------------------------------------

    def param_label(self, fn_name, param):
        return "p_%s_%s" % (self.label_for(fn_name), self.label_for(param))

    def gen_functions(self):
        for name, fn in self.functions.items():
            self.label("FN_" + self.label_for(name))
            saved = self.param_map
            self.param_map = {param.upper(): self.param_label(name, param)
                              for param in fn.params}
            self.for_stack = []
            self.gen_num(fn.expr)
            self.param_map = saved
            self.emit("rts")

    # -- program ----------------------------------------------------------

    def compile(self):
        self.emit("sei")
        self.emit("cld")
        self.emit("ldx #$FF")
        self.emit("txs")
        self.emit("lda #<heap_start")
        self.emit("sta rt_heap")
        self.emit("lda #>heap_start")
        self.emit("sta rt_heap+1")
        self.emit("lda #<data_table")
        self.emit("sta rt_data_ptr")
        self.emit("lda #>data_table")
        self.emit("sta rt_data_ptr+1")
        self.emit("lda #<rt_data_lines")
        self.emit("sta rt_data_lines_ptr")
        self.emit("lda #>rt_data_lines")
        self.emit("sta rt_data_lines_ptr+1")
        self.emit("jsr rt_init")
        first = self.line_labels[self.program.lines[0].number]
        self.emit("jmp " + first)

        for line in self.program.lines:
            self.label(self.line_labels[line.number])
            for stmt in line.statements:
                self.statement(stmt)

        if self.for_stack:
            raise BasicError("FOR without NEXT (%s)" % self.for_stack[-1][1],
                             self.program.lines[-1].number)
        self.emit("jmp rt_halt")

        self.gen_functions()

        # validate GOTO/GOSUB targets
        for target, line in self.jumps:
            if target not in self.line_labels:
                raise BasicError("GOTO/GOSUB to missing line %d" % target, line)

        self.raw("")
        self.raw("; ---- runtime ----")
        with open(RUNTIME_PATH, "r") as handle:
            self.raw(handle.read())

        self.raw("")
        self.raw("; ---- generated data ----")
        for name in sorted(self.scalars):
            label = self.scalars[name]
            size = 2 if name.endswith("$") else 4
            self.raw("%s  .res %d" % (label, size))
        for name in sorted(self.arrays):
            dims = self.arrays[name]
            count = 1
            for dim in dims:
                count *= dim + 1
            size = 2 if name.endswith("$") else 4
            self.raw("a_%s  .res %d" % (self.label_for(name), count * size))
        for label in self.param_vars:
            self.raw("%s  .res 4" % label)
        for text, label in sorted(self.literals.items(), key=lambda item: item[1]):
            data = [ord(char) & 0xFF for char in text] + [0]
            self.raw("%s:" % label)
            for start in range(0, len(data), 16):
                chunk = data[start:start + 16]
                self.raw("        .byte " + ",".join("$%02X" % byte
                                                     for byte in chunk))
        if not self.literals:
            self.raw("rt_dummy_literal:")
            self.raw("        .byte 0")

        self.raw("data_table:")
        current_line = None
        for line, kind, value in self.data_items:
            if line != current_line and any(entry[0] == line
                                            for entry in self.data_lines):
                self.raw("D_%d:" % line)
                current_line = line
            if kind == "num":
                self.raw("        .byte 0")
                self.raw("        .byte " + ",".join("$%02X" % byte
                                                    for byte in bytes_of(value)))
            else:
                self.raw("        .byte 1")
                self.raw("        .word " + value)
        self.raw("        .byte 2")
        self.raw("rt_data_lines:")
        for line, label in self.data_lines:
            self.raw("        .word %d,%s" % (line, label))
        self.raw("        .word $FFFF")
        self.raw("heap_start:")
        self.raw("")

        source = "\n".join(self.text) + "\n"
        return source


def generate(program):
    """Return (assembly source, codegen) for a parsed program."""
    codegen = CodeGen(program)
    return codegen.compile(), codegen
