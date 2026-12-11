/* Self-contained 6502 assembler and Oric tape writer. */
#include "oc.h"

#define UNKNOWN 0xFFFF

typedef struct {
    const char *name;
    int imp, acc, imm, zp, zpx, zpy, abs, abx, aby, inx, iny, ind, rel;
} OpDef;

static const OpDef OPS[] = {
    { "adc", -1, -1, 0x69, 0x65, 0x75, -1, 0x6D, 0x7D, 0x79, 0x61, 0x71, -1, -1 },
    { "and", -1, -1, 0x29, 0x25, 0x35, -1, 0x2D, 0x3D, 0x39, 0x21, 0x31, -1, -1 },
    { "asl", -1, 0x0A, -1, 0x06, 0x16, -1, 0x0E, 0x1E, -1, -1, -1, -1, -1 },
    { "bcc", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x90 },
    { "bcs", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0xB0 },
    { "beq", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0xF0 },
    { "bmi", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x30 },
    { "bne", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0xD0 },
    { "bpl", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x10 },
    { "bvc", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x50 },
    { "bvs", -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x70 },
    { "bit", -1, -1, -1, 0x24, -1, -1, 0x2C, -1, -1, -1, -1, -1, -1 },
    { "brk", 0x00, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "clc", 0x18, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "cld", 0xD8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "cli", 0x58, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "clv", 0xB8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "cmp", -1, -1, 0xC9, 0xC5, 0xD5, -1, 0xCD, 0xDD, 0xD9, 0xC1, 0xD1, -1, -1 },
    { "cpx", -1, -1, 0xE0, 0xE4, -1, -1, 0xEC, -1, -1, -1, -1, -1, -1 },
    { "cpy", -1, -1, 0xC0, 0xC4, -1, -1, 0xCC, -1, -1, -1, -1, -1, -1 },
    { "dec", -1, -1, -1, 0xC6, 0xD6, -1, 0xCE, 0xDE, -1, -1, -1, -1, -1 },
    { "dex", 0xCA, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "dey", 0x88, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "eor", -1, -1, 0x49, 0x45, 0x55, -1, 0x4D, 0x5D, 0x59, 0x41, 0x51, -1, -1 },
    { "inc", -1, -1, -1, 0xE6, 0xF6, -1, 0xEE, 0xFE, -1, -1, -1, -1, -1 },
    { "inx", 0xE8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "iny", 0xC8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "jmp", -1, -1, -1, -1, -1, -1, 0x4C, -1, -1, -1, -1, 0x6C, -1 },
    { "jsr", -1, -1, -1, -1, -1, -1, 0x20, -1, -1, -1, -1, -1, -1 },
    { "lda", -1, -1, 0xA9, 0xA5, 0xB5, -1, 0xAD, 0xBD, 0xB9, 0xA1, 0xB1, -1, -1 },
    { "ldx", -1, -1, 0xA2, 0xA6, -1, 0xB6, 0xAE, -1, 0xBE, -1, -1, -1, -1 },
    { "ldy", -1, -1, 0xA0, 0xA4, 0xB4, -1, 0xAC, 0xBC, -1, -1, -1, -1, -1 },
    { "lsr", -1, 0x4A, -1, 0x46, 0x56, -1, 0x4E, 0x5E, -1, -1, -1, -1, -1 },
    { "nop", 0xEA, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "ora", -1, -1, 0x09, 0x05, 0x15, -1, 0x0D, 0x1D, 0x19, 0x01, 0x11, -1, -1 },
    { "pha", 0x48, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "php", 0x08, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "pla", 0x68, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "plp", 0x28, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "rol", -1, 0x2A, -1, 0x26, 0x36, -1, 0x2E, 0x3E, -1, -1, -1, -1, -1 },
    { "ror", -1, 0x6A, -1, 0x66, 0x76, -1, 0x6E, 0x7E, -1, -1, -1, -1, -1 },
    { "rti", 0x40, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "rts", 0x60, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "sbc", -1, -1, 0xE9, 0xE5, 0xF5, -1, 0xED, 0xFD, 0xF9, 0xE1, 0xF1, -1, -1 },
    { "sec", 0x38, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "sed", 0xF8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "sei", 0x78, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "sta", -1, -1, -1, 0x85, 0x95, -1, 0x8D, 0x9D, 0x99, 0x81, 0x91, -1, -1 },
    { "stx", -1, -1, -1, 0x86, -1, 0x96, 0x8E, -1, -1, -1, -1, -1, -1 },
    { "sty", -1, -1, -1, 0x84, 0x94, -1, 0x8C, -1, -1, -1, -1, -1, -1 },
    { "tax", 0xAA, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "tay", 0xA8, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "tsx", 0xBA, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "txa", 0x8A, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "txs", 0x9A, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { "tya", 0x98, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1 },
    { NULL, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
};

static const OpDef *find_op(const char *name)
{
    int i;
    for (i = 0; OPS[i].name; i++)
        if (strcmp(OPS[i].name, name) == 0)
            return &OPS[i];
    return NULL;
}

static const char *inverse_branch(const char *name)
{
    if (strcmp(name, "bcc") == 0) return "bcs";
    if (strcmp(name, "bcs") == 0) return "bcc";
    if (strcmp(name, "beq") == 0) return "bne";
    if (strcmp(name, "bne") == 0) return "beq";
    if (strcmp(name, "bmi") == 0) return "bpl";
    if (strcmp(name, "bpl") == 0) return "bmi";
    if (strcmp(name, "bvc") == 0) return "bvs";
    if (strcmp(name, "bvs") == 0) return "bvc";
    return NULL;
}

/* -- symbol table ------------------------------------------------------- */
typedef struct {
    char *name;
    int value;
    int defined;
} Symbol;

typedef struct {
    Symbol *items;
    int count;
    int cap;
} SymTab;

static Symbol *sym_find(SymTab *tab, const char *name)
{
    int i;
    for (i = 0; i < tab->count; i++)
        if (strcmp(tab->items[i].name, name) == 0)
            return &tab->items[i];
    return NULL;
}

static Symbol *sym_get(SymTab *tab, const char *name)
{
    Symbol *sym = sym_find(tab, name);
    if (sym)
        return sym;
    if (tab->count == tab->cap) {
        tab->cap = tab->cap ? tab->cap * 2 : 128;
        tab->items = xrealloc(tab->items, sizeof(Symbol) * (size_t)tab->cap);
    }
    sym = &tab->items[tab->count++];
    sym->name = xstrdup(name);
    sym->value = UNKNOWN;
    sym->defined = 0;
    return sym;
}

/* -- assembler expressions ---------------------------------------------- */
typedef struct {
    char kind;      /* 'n' number, 's' symbol, 'o' operator */
    int value;
    char *text;
} ExprTok;

typedef struct {
    ExprTok *toks;
    int ntok;
    int cap;
    int pos;
    SymTab *symbols;
    int pc;
    int lineno;
    int unknown;
    char *missing;
} Expr;

static void expr_fail(Expr *expr, const char *message)
{
    fail_asm(expr->lineno, "%s", message);
}

static void expr_push(Expr *expr, char kind, int value, const char *text)
{
    if (expr->ntok == expr->cap) {
        expr->cap = expr->cap ? expr->cap * 2 : 16;
        expr->toks = xrealloc(expr->toks, sizeof(ExprTok) * (size_t)expr->cap);
    }
    expr->toks[expr->ntok].kind = kind;
    expr->toks[expr->ntok].value = value;
    expr->toks[expr->ntok].text = (char *)text;
    expr->ntok++;
}

static void expr_tokenize(Expr *expr, const char *text)
{
    const char *pos = text;

    expr->toks = NULL;
    expr->ntok = expr->cap = 0;
    while (*pos) {
        while (*pos && isspace((unsigned char)*pos))
            pos++;
        if (!*pos)
            break;
        if (*pos == '$' && isxdigit((unsigned char)pos[1])) {
            char *end;
            long value = strtol(pos + 1, &end, 16);
            expr_push(expr, 'n', (int)value, NULL);
            pos = end;
        } else if (*pos == '%' && (pos[1] == '0' || pos[1] == '1')) {
            int value = 0;
            pos++;
            while (*pos == '0' || *pos == '1') {
                value = value * 2 + (*pos - '0');
                pos++;
            }
            expr_push(expr, 'n', value, NULL);
        } else if (pos[0] == '0' && (pos[1] == 'x' || pos[1] == 'X') &&
                   isxdigit((unsigned char)pos[2])) {
            char *end;
            long value = strtol(pos + 2, &end, 16);
            expr_push(expr, 'n', (int)value, NULL);
            pos = end;
        } else if (isdigit((unsigned char)*pos)) {
            char *end;
            long value = strtol(pos, &end, 10);
            expr_push(expr, 'n', (int)value, NULL);
            pos = end;
        } else if (*pos == '\'' && pos[1] && pos[2] == '\'') {
            expr_push(expr, 'n', (unsigned char)pos[1], NULL);
            pos += 3;
        } else if (isalpha((unsigned char)*pos) || *pos == '_' || *pos == '.') {
            const char *start = pos;
            while (isalnum((unsigned char)*pos) || *pos == '_' || *pos == '.')
                pos++;
            expr_push(expr, 's', 0, xstrndup(start, (size_t)(pos - start)));
        } else {
            expr_push(expr, 'o', 0, xstrndup(pos, 1));
            pos++;
        }
    }
}

static char *g_missing;

static ExprTok *expr_peek(Expr *expr)
{
    return expr->pos < expr->ntok ? &expr->toks[expr->pos] : NULL;
}

static ExprTok *expr_take(Expr *expr)
{
    ExprTok *tok = expr_peek(expr);
    if (tok)
        expr->pos++;
    return tok;
}

static int expr_sum(Expr *expr);

static int expr_atom(Expr *expr)
{
    ExprTok *tok = expr_take(expr);
    char message[160];

    if (!tok)
        expr_fail(expr, "unexpected end of expression");
    if (tok->kind == 'n')
        return tok->value;
    if (tok->kind == 's') {
        Symbol *sym;
        if (strcmp(tok->text, "a") == 0 || strcmp(tok->text, "A") == 0)
            expr_fail(expr, "'a' is only valid as an accumulator operand");
        sym = sym_find(expr->symbols, tok->text);
        if (!sym || !sym->defined) {
            expr->unknown = 1;
            if (!g_missing)
                g_missing = xstrdup(tok->text);
            if (!expr->missing)
                expr->missing = xstrdup(tok->text);
            return UNKNOWN;
        }
        return sym->value;
    }
    if (tok->kind == 'o' && tok->text[0] == '(') {
        int value = expr_sum(expr);
        ExprTok *close = expr_take(expr);
        if (!close || close->kind != 'o' || close->text[0] != ')')
            expr_fail(expr, "missing ')'");
        return value;
    }
    if (tok->kind == 'o' && tok->text[0] == '*')
        return expr->pc;
    snprintf(message, sizeof(message), "unexpected token '%s'",
             tok->text ? tok->text : "?");
    expr_fail(expr, message);
    return 0;
}

static int expr_unary(Expr *expr)
{
    ExprTok *tok = expr_peek(expr);
    if (tok && tok->kind == 'o' &&
        (tok->text[0] == '-' || tok->text[0] == '<' ||
         tok->text[0] == '>' || tok->text[0] == '~')) {
        char op = tok->text[0];
        int value;
        expr->pos++;
        value = expr_unary(expr);
        if (op == '-')
            return -value;
        if (op == '<')
            return value & 0xFF;
        if (op == '>')
            return (value >> 8) & 0xFF;
        return (~value) & 0xFFFF;
    }
    return expr_atom(expr);
}

static int expr_product(Expr *expr)
{
    int value = expr_unary(expr);
    while (1) {
        ExprTok *tok = expr_peek(expr);
        char op;
        int rhs;
        if (!tok || tok->kind != 'o' ||
            (tok->text[0] != '*' && tok->text[0] != '/'))
            break;
        op = tok->text[0];
        expr->pos++;
        rhs = expr_unary(expr);
        if (op == '*') {
            value *= rhs;
        } else {
            if (rhs == 0)
                expr_fail(expr, "division by zero");
            value /= rhs;
        }
    }
    return value;
}

static int expr_sum(Expr *expr)
{
    int value = expr_product(expr);
    while (1) {
        ExprTok *tok = expr_peek(expr);
        char op;
        int rhs;
        if (!tok || tok->kind != 'o')
            break;
        op = tok->text[0];
        if (op != '+' && op != '-' && op != '|' && op != '&')
            break;
        expr->pos++;
        rhs = expr_product(expr);
        if (op == '+')
            value += rhs;
        else if (op == '-')
            value -= rhs;
        else if (op == '|')
            value |= rhs;
        else
            value &= rhs;
    }
    return value;
}

static int eval_expr(Expr *expr, const char *text, SymTab *symbols, int pc,
                     int lineno, int *known)
{
    int value;
    const char *pos = text;

    expr->symbols = symbols;
    expr->pc = pc;
    expr->lineno = lineno;
    expr->pos = 0;
    expr->unknown = 0;
    expr->missing = NULL;
    while (*pos && isspace((unsigned char)*pos))
        pos++;
    expr_tokenize(expr, pos);
    value = expr_sum(expr);
    if (expr->pos != expr->ntok)
        expr_fail(expr, "trailing characters in expression");
    if (known)
        *known = !expr->unknown;
    return value;
}

/* -- source statements -------------------------------------------------- */
typedef struct {
    int kind;       /* 0 label, 1 equ, 2 directive, 3 instruction */
    char *a;
    char *b;
    int lineno;
} Stmt;

typedef struct {
    Stmt *items;
    int count;
    int cap;
} StmtList;

static void stmt_add(StmtList *list, int kind, const char *a, const char *b,
                     int lineno)
{
    if (list->count == list->cap) {
        list->cap = list->cap ? list->cap * 2 : 256;
        list->items = xrealloc(list->items, sizeof(Stmt) * (size_t)list->cap);
    }
    list->items[list->count].kind = kind;
    list->items[list->count].a = a ? xstrdup(a) : NULL;
    list->items[list->count].b = b ? xstrdup(b) : NULL;
    list->items[list->count].lineno = lineno;
    list->count++;
}

static int name_start(char ch)
{
    return isalpha((unsigned char)ch) || ch == '_' || ch == '.';
}

static int name_char(char ch)
{
    return isalnum((unsigned char)ch) || ch == '_' || ch == '.';
}

static const char *skip_space(const char *pos)
{
    while (*pos && isspace((unsigned char)*pos))
        pos++;
    return pos;
}

/* Split "expr,x" at the top level; returns a malloc'd index suffix (lowercase)
 * and stores the expression part in *body. */
static char *split_operand(const char *text, char **body)
{
    int depth = 0, in_quote = 0;
    size_t i;
    for (i = 0; text[i]; i++) {
        char ch = text[i];
        if (ch == '"') {
            in_quote = !in_quote;
        } else if (in_quote) {
            continue;
        } else if (ch == '(' || ch == '[') {
            depth++;
        } else if (ch == ')' || ch == ']') {
            depth--;
        } else if (ch == ',' && depth == 0) {
            size_t len = i;
            char *index = xstrdup(skip_space(text + i + 1));
            char *lower = index;
            while (*lower) {
                *lower = (char)tolower((unsigned char)*lower);
                lower++;
            }
            while (len && isspace((unsigned char)text[len - 1]))
                len--;
            *body = xstrndup(text, len);
            return index;
        }
    }
    {
        const char *start = text;
        size_t len;
        while (*start && isspace((unsigned char)*start))
            start++;
        len = strlen(start);
        while (len && isspace((unsigned char)start[len - 1]))
            len--;
        *body = xstrndup(start, len);
    }
    return xstrdup("");
}

static void parse_source(const char *source, StmtList *out)
{
    const char *cursor = source;
    int lineno = 0;

    while (*cursor) {
        const char *end = strchr(cursor, '\n');
        size_t raw_len = end ? (size_t)(end - cursor) : strlen(cursor);
        char *raw = xstrndup(cursor, raw_len);
        char *line = raw;
        char *semi = strchr(line, ';');
        int done = 0;

        lineno++;
        if (semi)
            *semi = 0;

        while (1) {
            char *colon;
            const char *start = skip_space(line);
            if (!name_start(*start))
                break;
            colon = (char *)start;
            while (*colon && name_char(*colon))
                colon++;
            {
                const char *after = skip_space(colon);
                if (*after != ':')
                    break;
                {
                    char *name = xstrndup(start, (size_t)(colon - start));
                    stmt_add(out, 0, name, NULL, lineno);
                    free(name);
                }
                line = (char *)after + 1;
            }
        }

        {
            const char *start = skip_space(line);
            if (*start) {
                char *eq = NULL;
                const char *pos = start;
                if (name_start(*pos)) {
                    while (*pos && name_char(*pos))
                        pos++;
                    {
                        const char *after = skip_space(pos);
                        if (*after == '=') {
                            eq = (char *)after;
                        }
                    }
                }
                if (eq) {
                    char *name = xstrndup(start, (size_t)(pos - start));
                    char *value = xstrdup(skip_space(eq + 1));
                    stmt_add(out, 1, name, value, lineno);
                    free(name);
                    free(value);
                    done = 1;
                }
            }
        }

        if (!done) {
            const char *start = skip_space(line);
            if (*start == '.') {
                const char *name = start + 1;
                const char *pos = name;
                char *directive;
                char *operand;
                while (*pos && name_char(*pos))
                    pos++;
                directive = xstrndup(name, (size_t)(pos - name));
                {
                    char *lower = directive;
                    while (*lower) {
                        *lower = (char)tolower((unsigned char)*lower);
                        lower++;
                    }
                }
                operand = xstrdup(skip_space(pos));
                stmt_add(out, 2, directive, operand, lineno);
                free(directive);
                free(operand);
                done = 1;
            }
        }

        if (!done) {
            const char *start = skip_space(line);
            const char *pos = start;
            char *mnemonic;
            char *original;
            if (name_start(*start)) {
                while (*pos && name_char(*pos))
                    pos++;
                mnemonic = xstrndup(start, (size_t)(pos - start));
                original = xstrdup(mnemonic);
                {
                    char *lower = mnemonic;
                    while (*lower) {
                        *lower = (char)tolower((unsigned char)*lower);
                        lower++;
                    }
                }
                if (!find_op(mnemonic)) {
                    /* a ca65 style "name .res 4" line without the colon */
                    const char *after = skip_space(pos);
                    if (*after == '.' && find_op(mnemonic) == NULL) {
                        char *label = original;
                        stmt_add(out, 0, label, NULL, lineno);
                        free(label);
                        /* re-parse the rest as a directive */
                        {
                            const char *dstart = after + 1;
                            const char *dpos = dstart;
                            char *directive;
                            char *operand;
                            while (*dpos && name_char(*dpos))
                                dpos++;
                            directive = xstrndup(dstart,
                                                 (size_t)(dpos - dstart));
                            {
                                char *lower = directive;
                                while (*lower) {
                                    *lower = (char)tolower((unsigned char)*lower);
                                    lower++;
                                }
                            }
                            operand = xstrdup(skip_space(dpos));
                            stmt_add(out, 2, directive, operand, lineno);
                            free(directive);
                            free(operand);
                        }
                        done = 1;
                    } else {
                        free(original);
                        fail_asm(lineno, "unknown mnemonic '%s'", mnemonic);
                    }
                } else {
                    char *operand = xstrdup(skip_space(pos));
                    stmt_add(out, 3, mnemonic, operand, lineno);
                    free(operand);
                    free(original);
                }
                free(mnemonic);
                done = 1;
            }
        }

        if (!done) {
            const char *start = skip_space(line);
            if (*start)
                fail_asm(lineno, "cannot parse '%s'", start);
        }

        free(raw);
        if (!end)
            break;
        cursor = end + 1;
    }
}

/* -- operand lists ------------------------------------------------------ */
static char **split_list(const char *text, int *count)
{
    char **items = NULL;
    int n = 0, depth = 0, in_quote = 0;
    size_t i, start = 0;

    for (i = 0; i <= strlen(text); i++) {
        char ch = text[i];
        if (ch == '"') {
            in_quote = !in_quote;
        } else if (!in_quote && (ch == '(' || ch == '[')) {
            depth++;
        } else if (!in_quote && (ch == ')' || ch == ']')) {
            depth--;
        } else if ((ch == ',' && depth == 0 && !in_quote) || ch == 0) {
            const char *piece = text + start;
            size_t len = i - start;
            const char *trimmed;
            while (len && isspace((unsigned char)piece[len - 1]))
                len--;
            trimmed = skip_space(piece);
            len -= (size_t)(trimmed - piece);
            items = xrealloc(items, sizeof(char *) * (size_t)(n + 1));
            items[n++] = xstrndup(trimmed, len);
            start = i + 1;
        }
    }
    *count = n;
    return items;
}

static void unquote(const char *text, Buf *out, int lineno)
{
    const char *start = skip_space(text);
    size_t len = strlen(start);
    const char *end;
    while (len && isspace((unsigned char)start[len - 1]))
        len--;
    end = start + len - 1;
    if (len < 2 || *start != '"' || *end != '"')
        fail_asm(lineno, "expected a quoted string");
    buf_addn(out, start + 1, len - 2);
}

/* -- encoding ----------------------------------------------------------- */
typedef struct {
    unsigned char bytes[8];
    int count;
} Encoding;

static void relaxed_add(int **relaxed, int *count, int lineno)
{
    int i;
    for (i = 0; i < *count; i++)
        if ((*relaxed)[i] == lineno)
            return;
    *relaxed = xrealloc(*relaxed, sizeof(int) * (size_t)(*count + 1));
    (*relaxed)[(*count)++] = lineno;
}

static int relaxed_has(int *relaxed, int count, int lineno)
{
    int i;
    for (i = 0; i < count; i++)
        if (relaxed[i] == lineno)
            return 1;
    return 0;
}

static Encoding encode_insn(const char *mnemonic, const char *operand, int pc,
                            SymTab *symbols, int lineno, int **relaxed,
                            int *relaxed_count, int *known_out)
{
    const OpDef *op = find_op(mnemonic);
    Encoding out;
    Expr expr;
    char *operand_copy;
    const char *trimmed;

    out.count = 0;
    *known_out = 1;
    memset(&expr, 0, sizeof(expr));
    trimmed = skip_space(operand);
    operand_copy = xstrdup(trimmed);

    if (!op)
        fail_asm(lineno, "unknown mnemonic '%s'", mnemonic);

    if (op->rel >= 0) {
        int known = 1;
        int target = eval_expr(&expr, operand_copy, symbols, pc, lineno, &known);
        int delta = known ? target - (pc + 2) : 0;
        int out_of_range = known && !(delta >= -128 && delta <= 127);
        *known_out = known;
        if (out_of_range)
            relaxed_add(relaxed, relaxed_count, lineno);
        if (out_of_range || relaxed_has(*relaxed, *relaxed_count, lineno)) {
            const char *inv = inverse_branch(mnemonic);
            const OpDef *inv_op = inv ? find_op(inv) : NULL;
            if (!inv_op)
                fail_asm(lineno, "cannot relax branch '%s'", mnemonic);
            out.bytes[out.count++] = (unsigned char)inv_op->rel;
            out.bytes[out.count++] = 3;
            out.bytes[out.count++] = 0x4C;
            out.bytes[out.count++] = (unsigned char)(target & 0xFF);
            out.bytes[out.count++] = (unsigned char)((target >> 8) & 0xFF);
        } else {
            out.bytes[out.count++] = (unsigned char)op->rel;
            out.bytes[out.count++] = (unsigned char)(delta & 0xFF);
        }
        free(operand_copy);
        return out;
    }

    if (!*operand_copy) {
        if (op->imp >= 0) {
            out.bytes[out.count++] = (unsigned char)op->imp;
            free(operand_copy);
            return out;
        }
        if (op->acc >= 0) {
            out.bytes[out.count++] = (unsigned char)op->acc;
            free(operand_copy);
            return out;
        }
        fail_asm(lineno, "%s needs an operand", mnemonic);
    }

    if (strlen(operand_copy) == 1 &&
        (operand_copy[0] == 'a' || operand_copy[0] == 'A') && op->acc >= 0) {
        out.bytes[out.count++] = (unsigned char)op->acc;
        free(operand_copy);
        return out;
    }

    if (operand_copy[0] == '#') {
        int known = 1;
        int value = eval_expr(&expr, operand_copy + 1, symbols, pc, 0, &known);
        *known_out = known;
        if (op->imm < 0)
            fail_asm(lineno, "%s has no immediate mode", mnemonic);
        if (known && !(value >= -128 && value <= 255))
            fail_asm(lineno, "immediate out of range: %d", value);
        out.bytes[out.count++] = (unsigned char)op->imm;
        out.bytes[out.count++] = (unsigned char)(value & 0xFF);
        free(operand_copy);
        return out;
    }

    if (operand_copy[0] == '(') {
        char *body = NULL;
        char *index = split_operand(operand_copy, &body);
        if (body[0] == '(') {
            size_t blen = strlen(body);
            if (blen > 3 && strcmp(body + blen - 3, ",x)") == 0) {
                int known = 1;
                char *inner = xstrndup(body + 1, blen - 4);
                int value = eval_expr(&expr, inner, symbols, pc, 0, &known);
                *known_out = known;
                free(inner);
                if (op->inx < 0)
                    fail_asm(lineno, "%s has no (zp,x) mode", mnemonic);
                if (known && value > 0xFF)
                    fail_asm(lineno, "(zp,x) operand not in zero page: $%04X",
                             value);
                out.bytes[out.count++] = (unsigned char)op->inx;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                free(body);
                free(index);
                free(operand_copy);
                return out;
            }
            if (body[blen - 1] == ')') {
                char *inner = xstrndup(body + 1, blen - 2);
                if (strcmp(index, "y") == 0) {
                    int known = 1;
                    int value = eval_expr(&expr, inner, symbols, pc, 0, &known);
                    *known_out = known;
                    if (op->iny < 0)
                        fail_asm(lineno, "%s has no (zp),y mode", mnemonic);
                    if (known && value > 0xFF)
                        fail_asm(lineno,
                                 "(zp),y operand not in zero page: $%04X",
                                 value);
                    out.bytes[out.count++] = (unsigned char)op->iny;
                    out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                    free(inner);
                    free(body);
                    free(index);
                    free(operand_copy);
                    return out;
                }
                if (!*index) {
                    int known = 1;
                    int value = eval_expr(&expr, inner, symbols, pc, 0, &known);
                    *known_out = known;
                    if (op->ind < 0)
                        fail_asm(lineno, "%s has no indirect mode", mnemonic);
                    out.bytes[out.count++] = (unsigned char)op->ind;
                    out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                    out.bytes[out.count++] =
                        (unsigned char)((value >> 8) & 0xFF);
                    free(inner);
                    free(body);
                    free(index);
                    free(operand_copy);
                    return out;
                }
                free(inner);
            }
        }
        fail_asm(lineno, "bad indirect operand '%s'", operand_copy);
    }

    {
        char *body = NULL;
        char *index = split_operand(operand_copy, &body);
        int known = 1;
        int value = eval_expr(&expr, body, symbols, pc, 0, &known);
        int zp_ok = known && value < 0x100;
        *known_out = known;
        if (strcmp(index, "x") == 0) {
            if (zp_ok && op->zpx >= 0) {
                out.bytes[out.count++] = (unsigned char)op->zpx;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
            } else if (op->abx >= 0) {
                out.bytes[out.count++] = (unsigned char)op->abx;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                out.bytes[out.count++] = (unsigned char)((value >> 8) & 0xFF);
            } else {
                fail_asm(lineno, "%s has no %s mode", mnemonic,
                         zp_ok ? "zpx" : "abx");
            }
        } else if (strcmp(index, "y") == 0) {
            if (zp_ok && op->zpy >= 0) {
                out.bytes[out.count++] = (unsigned char)op->zpy;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
            } else if (op->aby >= 0) {
                out.bytes[out.count++] = (unsigned char)op->aby;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                out.bytes[out.count++] = (unsigned char)((value >> 8) & 0xFF);
            } else {
                fail_asm(lineno, "%s has no %s mode", mnemonic,
                         zp_ok ? "zpy" : "aby");
            }
        } else if (!*index) {
            if (zp_ok && op->zp >= 0) {
                out.bytes[out.count++] = (unsigned char)op->zp;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
            } else if (op->abs >= 0) {
                out.bytes[out.count++] = (unsigned char)op->abs;
                out.bytes[out.count++] = (unsigned char)(value & 0xFF);
                out.bytes[out.count++] = (unsigned char)((value >> 8) & 0xFF);
            } else {
                fail_asm(lineno, "%s has no %s mode", mnemonic,
                         zp_ok ? "zp" : "abs");
            }
        } else {
            fail_asm(lineno, "bad index '%s'", index);
        }
        free(body);
        free(index);
    }
    free(operand_copy);
    return out;
}

/* -- assembly driver ---------------------------------------------------- */
static int same_symbols(SymTab *a, SymTab *b)
{
    int i;
    if (a->count != b->count)
        return 0;
    for (i = 0; i < a->count; i++) {
        Symbol *other = sym_find(b, a->items[i].name);
        if (!other || other->value != a->items[i].value)
            return 0;
    }
    return 1;
}

AsmResult assemble_text(const char *source, int org)
{
    char *last_missing = NULL;
    StmtList list = { NULL, 0, 0 };
    SymTab symbols = { NULL, 0, 0 };
    int *relaxed = NULL;
    int relaxed_count = 0;
    AsmResult result;
    int pass;

    parse_source(source, &list);

    for (pass = 0; pass < 10; pass++) {
        SymTab fresh = { NULL, 0, 0 };
        Buf out;
        int pc = org;
        int unresolved = 0;
        int i;
        char *missing = NULL;

        g_missing = NULL;
        buf_init(&out);
        for (i = 0; i < list.count; i++) {
            Stmt *stmt = &list.items[i];
            if (stmt->kind == 0) {
                Symbol *sym = sym_find(&fresh, stmt->a);
                if (sym)
                    fail_asm(stmt->lineno, "duplicate label '%s'", stmt->a);
                sym = sym_get(&fresh, stmt->a);
                sym->value = pc;
                sym->defined = 1;
            } else if (stmt->kind == 1) {
                Expr expr;
                int known = 1;
                int value = eval_expr(&expr, stmt->b, &symbols, pc,
                                      stmt->lineno, &known);
                Symbol *sym;
                if (!known) {
                    unresolved = 1;
                    if (expr.missing && !missing)
                        missing = xstrdup(expr.missing);
                }
                sym = sym_get(&fresh, stmt->a);
                sym->value = value;
                sym->defined = 1;
            } else if (stmt->kind == 2) {
                if (strcmp(stmt->a, "org") == 0) {
                    Expr expr;
                    int known = 1;
                    int value = eval_expr(&expr, stmt->b, &symbols, pc,
                                          stmt->lineno, &known);
                    if (!known) {
                        unresolved = 1;
                        if (expr.missing && !missing)
                            missing = xstrdup(expr.missing);
                        value = pc;
                    }
                    if (value < pc)
                        fail_asm(stmt->lineno,
                                 ".org cannot move backwards");
                    while (pc < value) {
                        buf_addc(&out, 0);
                        pc++;
                    }
                } else if (strcmp(stmt->a, "byte") == 0) {
                    char **items;
                    int count, j;
                    items = split_list(stmt->b, &count);
                    for (j = 0; j < count; j++) {
                        const char *item = skip_space(items[j]);
                        if (*item == '"') {
                            Buf text;
                            buf_init(&text);
                            unquote(item, &text, stmt->lineno);
                            buf_addn(&out, text.data, text.len);
                            pc += (int)text.len;
                            buf_free(&text);
                        } else {
                            Expr expr;
                            int known = 1;
                            int value = eval_expr(&expr, item, &symbols, pc,
                                                  stmt->lineno, &known);
                            if (!known) {
                                unresolved = 1;
                                if (expr.missing && !missing)
                                    missing = xstrdup(expr.missing);
                            }
                            buf_addc(&out, (char)(value & 0xFF));
                            pc++;
                        }
                        free(items[j]);
                    }
                    free(items);
                } else if (strcmp(stmt->a, "word") == 0) {
                    char **items;
                    int count, j;
                    items = split_list(stmt->b, &count);
                    for (j = 0; j < count; j++) {
                        Expr expr;
                        int known = 1;
                        int value = eval_expr(&expr, items[j], &symbols, pc,
                                              stmt->lineno, &known);
                        if (!known) {
                            unresolved = 1;
                            if (expr.missing && !missing)
                                missing = xstrdup(expr.missing);
                        }
                        buf_addc(&out, (char)(value & 0xFF));
                        buf_addc(&out, (char)((value >> 8) & 0xFF));
                        pc += 2;
                        free(items[j]);
                    }
                    free(items);
                } else if (strcmp(stmt->a, "text") == 0) {
                    Buf text;
                    buf_init(&text);
                    unquote(stmt->b, &text, stmt->lineno);
                    buf_addn(&out, text.data, text.len);
                    pc += (int)text.len;
                    buf_free(&text);
                } else if (strcmp(stmt->a, "res") == 0) {
                    Expr expr;
                    int known = 1;
                    int value = eval_expr(&expr, stmt->b, &symbols, pc,
                                          stmt->lineno, &known);
                    int j;
                    if (!known) {
                        unresolved = 1;
                        if (expr.missing && !missing)
                            missing = xstrdup(expr.missing);
                        value = 0;
                    }
                    for (j = 0; j < value; j++) {
                        buf_addc(&out, 0);
                        pc++;
                    }
                } else {
                    fail_asm(stmt->lineno, "unknown directive .%s", stmt->a);
                }
            } else {
                int known = 1;
                Encoding enc = encode_insn(stmt->a, stmt->b ? stmt->b : "", pc,
                                           &symbols, stmt->lineno, &relaxed,
                                           &relaxed_count, &known);
                int j;
                if (!known) {
                    unresolved = 1;
                    if (!missing)
                        missing = xstrdup("?");
                }
                for (j = 0; j < enc.count; j++) {
                    buf_addc(&out, (char)enc.bytes[j]);
                    pc++;
                }
            }
        }

        if (same_symbols(&fresh, &symbols) && !unresolved) {
            result.code = (unsigned char *)buf_take(&out);
            result.size = pc - org;
            result.syms = NULL;
            result.nsyms = fresh.count;
            if (fresh.count) {
                result.syms = xmalloc(sizeof(Sym) * (size_t)fresh.count);
                for (i = 0; i < fresh.count; i++) {
                    result.syms[i].name = fresh.items[i].name;
                    result.syms[i].value = fresh.items[i].value;
                }
            }
            return result;
        }
        if (missing) {
            free(last_missing);
            last_missing = missing;
        }
        buf_free(&out);
        /* merge the new symbols over the old */
        for (i = 0; i < fresh.count; i++) {
            Symbol *sym = sym_get(&symbols, fresh.items[i].name);
            sym->value = fresh.items[i].value;
            sym->defined = fresh.items[i].defined;
        }
        if (!unresolved && pass == 9)
            break;
    }
    fail_asm(0, "assembly did not converge (%d symbols, unresolved label "
             "'%s')", symbols.count, g_missing ? g_missing : "?");
    result.code = NULL;
    result.size = 0;
    result.syms = NULL;
    result.nsyms = 0;
    return result;
}

int symbol_lookup(AsmResult *result, const char *name)
{
    int i;
    for (i = 0; i < result->nsyms; i++)
        if (strcmp(result->syms[i].name, name) == 0)
            return result->syms[i].value;
    return -1;
}

/* -- tape writer -------------------------------------------------------- */
int build_tap(const char *name, const unsigned char *data, int size, int start,
              int autorun, Buf *out)
{
    int end;
    int i;

    if (size <= 0) {
        fprintf(stderr, "oc: error: empty program\n");
        return -1;
    }
    if (strlen(name) > 17) {
        fprintf(stderr, "oc: error: tape name longer than 17 characters\n");
        return -1;
    }
    end = start + size - 1;
    if (end > 0xFFFF) {
        fprintf(stderr, "oc: error: program does not fit in memory\n");
        return -1;
    }
    for (i = 0; i < 3; i++)
        buf_addc(out, 0x16);
    buf_addc(out, 0x24);
    buf_addc(out, 0);
    buf_addc(out, 0);
    buf_addc(out, (char)0x80);           /* machine code block */
    buf_addc(out, (char)(autorun ? 0xC7 : 0x00));
    buf_addc(out, (char)((end >> 8) & 0xFF));
    buf_addc(out, (char)(end & 0xFF));
    buf_addc(out, (char)((start >> 8) & 0xFF));
    buf_addc(out, (char)(start & 0xFF));
    buf_addc(out, 0);
    buf_add(out, name);
    buf_addc(out, 0);
    buf_addn(out, (const char *)data, (size_t)size);
    return 0;
}
