/* Recursive descent parser: token stream to AST. */
#include "oc.h"

static Tok *cur_toks;
static int cur_ntok;
static int cur_pos;
static int cur_line;

/* -- node helpers ------------------------------------------------------- */
Node *node_new(NodeType type, int line)
{
    Node *node = xmalloc(sizeof(Node));
    memset(node, 0, sizeof(Node));
    node->type = type;
    node->line = line;
    return node;
}

void node_add(Node *parent, Node *child)
{
    parent->kids = xrealloc(parent->kids,
                            sizeof(Node *) * (size_t)(parent->nkids + 1));
    parent->kids[parent->nkids++] = child;
}

void node_add_kids2(Node *parent, Node *child)
{
    parent->kids2 = xrealloc(parent->kids2,
                             sizeof(Node *) * (size_t)(parent->nkids2 + 1));
    parent->kids2[parent->nkids2++] = child;
}

void node_add_num(Node *parent, int value)
{
    parent->nums = xrealloc(parent->nums,
                            sizeof(int) * (size_t)(parent->nnums + 1));
    parent->nums[parent->nnums++] = value;
}

static void add_sep(Node *node, char sep)
{
    node->seps = xrealloc(node->seps, (size_t)(node->nseps + 1));
    node->seps[node->nseps++] = sep;
}

/* -- token helpers ------------------------------------------------------ */
static int at_end(void)
{
    return cur_pos >= cur_ntok;
}

static Tok *peek(int offset)
{
    int index = cur_pos + offset;
    if (index >= cur_ntok)
        return NULL;
    return &cur_toks[index];
}

static int peek_kw(const char *word)
{
    Tok *tok = peek(0);
    return tok && tok->kind == TK_KW && strcmp(tok->text, word) == 0;
}

static int peek_op(const char *value)
{
    Tok *tok = peek(0);
    return tok && tok->kind == TK_OP && strcmp(tok->text, value) == 0;
}

static int peek_punct(const char *value)
{
    Tok *tok = peek(0);
    return tok && tok->kind == TK_PUNCT && strcmp(tok->text, value) == 0;
}

static Tok *take(void)
{
    Tok *tok = peek(0);
    if (!tok)
        fail(cur_line, "unexpected end of line");
    cur_pos++;
    return tok;
}

static int accept_kw(const char *word)
{
    if (peek_kw(word)) {
        cur_pos++;
        return 1;
    }
    return 0;
}

static int accept_punct(const char *value)
{
    if (peek_punct(value)) {
        cur_pos++;
        return 1;
    }
    return 0;
}

static void expect_kw(const char *word)
{
    if (!accept_kw(word))
        fail(cur_line, "expected %s", word);
}

static void expect_punct(const char *value)
{
    if (!accept_punct(value))
        fail(cur_line, "expected '%s'", value);
}

/* -- forward declarations ----------------------------------------------- */
static Node *parse_expr(void);
static Node *parse_statement(void);
static Node **parse_block(int *count, int top);
static Node *parse_lvalue(void);

static Node *parse_lvalue_tail(const char *name)
{
    Node *node;
    if (accept_punct("(")) {
        node = node_new(N_ARRAY, cur_line);
        node->name = xstrdup(name);
        node_add(node, parse_expr());
        while (accept_punct(","))
            node_add(node, parse_expr());
        expect_punct(")");
        return node;
    }
    node = node_new(N_VAR, cur_line);
    node->name = xstrdup(name);
    return node;
}

static Node *parse_lvalue(void)
{
    Tok *tok = take();
    if (tok->kind != TK_IDENT)
        fail(cur_line, "expected a variable name");
    return parse_lvalue_tail(tok->text);
}

static int parse_line_number(void)
{
    Tok *tok = take();
    char *end = NULL;
    double value;
    if (tok->kind != TK_NUM)
        fail(cur_line, "expected a line number");
    if (strchr(tok->text, '.') || strchr(tok->text, 'E') ||
        strchr(tok->text, 'e'))
        fail(cur_line, "line numbers must be whole numbers");
    value = strtod(tok->text, &end);
    if (!end || *end)
        fail(cur_line, "line numbers must be whole numbers");
    return (int)value;
}

/* -- statements --------------------------------------------------------- */
static Node **parse_block(int *count, int top)
{
    Node **list = NULL;
    int n = 0;
    (void)top;

    while (1) {
        while (accept_punct(":"))
            ;
        if (at_end())
            break;
        if (peek_kw("ELSE"))
            break;
        list = xrealloc(list, sizeof(Node *) * (size_t)(n + 1));
        list[n++] = parse_statement();
        if (at_end())
            break;
        if (peek_punct(":"))
            continue;
        if (peek_kw("ELSE"))
            break;
        {
            Tok *tok = peek(0);
            fail(cur_line, "unexpected '%s'", tok->text);
        }
    }
    *count = n;
    return list;
}

static Node *stmt_let(void)
{
    Node *stmt, *target;
    cur_pos++;
    target = parse_lvalue();
    if (!peek_op("="))
        fail(cur_line, "expected '=' after LET variable");
    cur_pos++;
    stmt = node_new(S_ASSIGN, cur_line);
    stmt->x = target;
    stmt->y = parse_expr();
    return stmt;
}

static int print_done(void)
{
    return at_end() || peek_punct(":") || peek_kw("ELSE");
}

static Node *stmt_print(void)
{
    Node *stmt = node_new(S_PRINT, cur_line);
    cur_pos++;
    if (print_done())
        return stmt;
    while (1) {
        Node *expr = parse_expr();
        char sep = 0;
        if (peek_punct(";")) {
            sep = ';';
            cur_pos++;
        } else if (peek_punct(",")) {
            sep = ',';
            cur_pos++;
        }
        node_add(stmt, expr);
        add_sep(stmt, sep);
        if (!sep)
            break;
        if (print_done())
            break;
    }
    return stmt;
}

static Node *stmt_if(void)
{
    Node *stmt = node_new(S_IF, cur_line);
    Node *goto_node;
    int count = 0;
    cur_pos++;
    stmt->x = parse_expr();
    if (accept_kw("GOTO")) {
        goto_node = node_new(S_GOTO, cur_line);
        node_add_num(goto_node, parse_line_number());
        node_add(stmt, goto_node);
        return stmt;
    }
    expect_kw("THEN");
    if (peek(0) && peek(0)->kind == TK_NUM) {
        goto_node = node_new(S_GOTO, cur_line);
        node_add_num(goto_node, parse_line_number());
        node_add(stmt, goto_node);
    } else {
        Node **body = parse_block(&count, 0);
        int i;
        for (i = 0; i < count; i++)
            node_add(stmt, body[i]);
        free(body);
    }
    if (accept_kw("ELSE")) {
        if (peek(0) && peek(0)->kind == TK_NUM) {
            goto_node = node_new(S_GOTO, cur_line);
            node_add_num(goto_node, parse_line_number());
            node_add_kids2(stmt, goto_node);
        } else {
            Node **body = parse_block(&count, 0);
            int i;
            for (i = 0; i < count; i++)
                node_add_kids2(stmt, body[i]);
            free(body);
        }
    }
    return stmt;
}

static Node *stmt_goto(void)
{
    Node *stmt = node_new(S_GOTO, cur_line);
    cur_pos++;
    node_add_num(stmt, parse_line_number());
    return stmt;
}

static Node *stmt_gosub(void)
{
    Node *stmt = node_new(S_GOSUB, cur_line);
    cur_pos++;
    node_add_num(stmt, parse_line_number());
    return stmt;
}

static Node *stmt_on(void)
{
    Node *stmt = node_new(S_ON, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (accept_kw("GOTO"))
        stmt->name = xstrdup("GOTO");
    else if (accept_kw("GOSUB"))
        stmt->name = xstrdup("GOSUB");
    else
        fail(cur_line, "expected GOTO or GOSUB after ON");
    node_add_num(stmt, parse_line_number());
    while (accept_punct(","))
        node_add_num(stmt, parse_line_number());
    return stmt;
}

static Node *stmt_for(void)
{
    Node *stmt = node_new(S_FOR, cur_line);
    Node *var;
    cur_pos++;
    var = parse_lvalue();
    if (var->type != N_VAR || (strlen(var->name) &&
                               var->name[strlen(var->name) - 1] == '$'))
        fail(cur_line, "FOR needs a numeric variable");
    if (!peek_op("="))
        fail(cur_line, "expected '=' after FOR variable");
    cur_pos++;
    stmt->name = xstrdup(var->name);
    stmt->x = parse_expr();
    expect_kw("TO");
    stmt->y = parse_expr();
    if (accept_kw("STEP"))
        stmt->z = parse_expr();
    return stmt;
}

static Node *stmt_next(void)
{
    Node *stmt = node_new(S_NEXT, cur_line);
    cur_pos++;
    if (peek(0) && peek(0)->kind == TK_IDENT) {
        Node *var = node_new(N_VAR, cur_line);
        var->name = xstrdup(take()->text);
        node_add(stmt, var);
        while (accept_punct(",")) {
            Tok *tok = take();
            if (tok->kind != TK_IDENT)
                fail(cur_line, "expected a variable after NEXT");
            var = node_new(N_VAR, cur_line);
            var->name = xstrdup(tok->text);
            node_add(stmt, var);
        }
    }
    return stmt;
}

static Node *stmt_dim(void)
{
    Node *stmt = node_new(S_DIM, cur_line);
    cur_pos++;
    while (1) {
        Tok *tok = take();
        Node *decl;
        if (tok->kind != TK_IDENT)
            fail(cur_line, "expected an array name");
        decl = node_new(N_DDIM, cur_line);
        decl->name = xstrdup(tok->text);
        expect_punct("(");
        node_add(decl, parse_expr());
        while (accept_punct(","))
            node_add(decl, parse_expr());
        expect_punct(")");
        node_add(stmt, decl);
        if (!accept_punct(","))
            break;
    }
    return stmt;
}

static Node *stmt_data(void)
{
    Node *stmt = node_new(S_DATA, cur_line);
    cur_pos++;
    while (1) {
        Tok *tok = peek(0);
        Node *item;
        if (!tok)
            break;
        item = node_new(N_DITEM, cur_line);
        if (tok->kind == TK_NUM) {
            cur_pos++;
            item->flag = 0;
            item->num = strtod(tok->text, NULL);
        } else if (tok->kind == TK_STR) {
            cur_pos++;
            item->flag = 1;
            item->str = xstrdup(tok->text);
        } else if (tok->kind == TK_IDENT) {
            cur_pos++;
            item->flag = 1;
            item->str = xstrdup(tok->text);
        } else {
            fail(cur_line, "unsupported DATA item '%s'", tok->text);
            return NULL;
        }
        node_add(stmt, item);
        if (!accept_punct(","))
            break;
    }
    return stmt;
}

static Node *stmt_read(void)
{
    Node *stmt = node_new(S_READ, cur_line);
    cur_pos++;
    node_add(stmt, parse_lvalue());
    while (accept_punct(","))
        node_add(stmt, parse_lvalue());
    return stmt;
}

static Node *stmt_restore(void)
{
    Node *stmt = node_new(S_RESTORE, cur_line);
    cur_pos++;
    if (peek(0) && peek(0)->kind == TK_NUM) {
        stmt->x = node_new(N_NUM, cur_line);
        stmt->x->num = parse_line_number();
    }
    return stmt;
}

static Node *stmt_end(void)
{
    Node *stmt = node_new(S_END, cur_line);
    cur_pos++;
    return stmt;
}

static Node *stmt_cls(void)
{
    Node *stmt = node_new(S_CLS, cur_line);
    cur_pos++;
    return stmt;
}

static Node *stmt_text(void)
{
    Node *stmt = node_new(S_TEXT, cur_line);
    cur_pos++;
    return stmt;
}

static Node *stmt_poke(void)
{
    Node *stmt = node_new(S_POKE, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "POKE needs an address and a value");
    stmt->y = parse_expr();
    return stmt;
}

static Node *stmt_input(void)
{
    Node *stmt = node_new(S_INPUT, cur_line);
    Tok *tok;
    cur_pos++;
    tok = peek(0);
    if (tok && tok->kind == TK_STR) {
        stmt->str = xstrdup(take()->text);
        if (!(accept_punct(";") || accept_punct(",")))
            fail(cur_line, "expected ';' after the INPUT prompt");
    }
    while (1) {
        Node *target = parse_lvalue();
        if (target->type != N_VAR)
            fail(cur_line, "INPUT only supports simple variables");
        node_add(stmt, target);
        if (!accept_punct(","))
            break;
    }
    if (!stmt->nkids)
        fail(cur_line, "INPUT needs a variable");
    return stmt;
}

static Node *stmt_get(void)
{
    Node *stmt = node_new(S_GET, cur_line);
    Node *target;
    cur_pos++;
    target = parse_lvalue();
    if (strlen(target->name) == 0 ||
        target->name[strlen(target->name) - 1] != '$')
        fail(cur_line, "GET needs a string variable");
    stmt->x = target;
    return stmt;
}

static Node *stmt_hires(void)
{
    Node *stmt = node_new(S_HIRES, cur_line);
    cur_pos++;
    return stmt;
}

static Node *stmt_sound(void)
{
    Node *stmt = node_new(S_SOUND, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    while (accept_punct(","))
        node_add(stmt, parse_expr());
    if (stmt->nkids != 2)
        fail(cur_line, "SOUND needs channel, period and duration");
    stmt->y = stmt->kids[0];
    stmt->z = stmt->kids[1];
    free(stmt->kids);
    stmt->kids = NULL;
    stmt->nkids = 0;
    return stmt;
}

static Node *stmt_play(void)
{
    Node *stmt = node_new(S_PLAY, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_plot(void)
{
    Node *stmt = node_new(S_PLOT, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "PLOT needs an X and a Y coordinate");
    stmt->y = parse_expr();
    return stmt;
}

static Node *stmt_draw(void)
{
    Node *stmt = node_new(S_DRAW, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "DRAW needs an X and a Y coordinate");
    stmt->y = parse_expr();
    return stmt;
}

static Node *stmt_circle(void)
{
    Node *stmt = node_new(S_CIRCLE, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_curset(void)
{
    Node *stmt = node_new(S_CURSET, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "CURSET needs an X and a Y coordinate");
    stmt->y = parse_expr();
    if (accept_punct(","))
        stmt->z = parse_expr();
    return stmt;
}

static Node *stmt_curmov(void)
{
    Node *stmt = node_new(S_CURMOV, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "CURMOV needs an X and a Y coordinate");
    stmt->y = parse_expr();
    return stmt;
}

static Node *stmt_lores(void)
{
    Node *stmt = node_new(S_LORES, cur_line);
    cur_pos++;
    /* LORES [n]: the mode number is optional. */
    if (peek(0) && (peek(0)->kind == TK_NUM || peek(0)->kind == TK_IDENT ||
                    (peek(0)->kind == TK_PUNCT &&
                     strcmp(peek(0)->text, "(") == 0)))
        stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_inverse(void)
{
    Node *stmt = node_new(S_INVERSE, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_char(void)
{
    Node *stmt = node_new(S_CHAR, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (accept_punct(",")) {          /* CHAR x,y,code */
        stmt->y = parse_expr();
        if (!accept_punct(","))
            fail(cur_line, "CHAR needs a character code after x,y");
        stmt->z = parse_expr();
    }
    return stmt;
}

static Node *stmt_pattern(void)
{
    Node *stmt = node_new(S_PATTERN, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_until(void)
{
    Node *stmt = node_new(S_UNTIL, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_doke(void)
{
    Node *stmt = node_new(S_DOKE, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "DOKE needs an address and a value");
    stmt->y = parse_expr();
    return stmt;
}

static Node *stmt_def(void)
{
    Node *stmt = node_new(S_DEF, cur_line);
    Tok *name;
    cur_pos++;
    expect_kw("FN");
    name = take();
    if (name->kind != TK_IDENT)
        fail(cur_line, "expected a function name after DEF FN");
    stmt->name = xstrdup(name->text);
    if (accept_punct("(")) {
        while (1) {
            Tok *param = take();
            Node *var;
            if (param->kind != TK_IDENT)
                fail(cur_line, "expected a parameter name");
            var = node_new(N_VAR, cur_line);
            var->name = xstrdup(param->text);
            node_add(stmt, var);
            if (!accept_punct(","))
                break;
        }
        expect_punct(")");
    }
    if (!peek_op("="))
        fail(cur_line, "expected '=' in DEF FN");
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_ink(void)
{
    Node *stmt = node_new(S_INK, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_paper(void)
{
    Node *stmt = node_new(S_PAPER, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_fill(void)
{
    Node *stmt = node_new(S_FILL, cur_line);
    cur_pos++;
    /* FILL [pattern]: the interpreter's optional pattern byte, which is the
       same as PATTERN before the fill. */
    if (peek(0) && (peek(0)->kind == TK_NUM || peek(0)->kind == TK_IDENT ||
                    (peek(0)->kind == TK_PUNCT &&
                     strcmp(peek(0)->text, "(") == 0)))
        stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_call(void)
{
    Node *stmt = node_new(S_CALL, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    return stmt;
}

static Node *stmt_wait(void)
{
    Node *stmt = node_new(S_WAIT, cur_line);
    cur_pos++;
    stmt->x = parse_expr();
    if (!accept_punct(","))
        fail(cur_line, "WAIT needs an address and a mask");
    stmt->y = parse_expr();
    if (accept_punct(","))
        stmt->z = parse_expr();
    return stmt;
}

static Node *stmt_nullary(NodeType type)
{
    Node *stmt = node_new(type, cur_line);
    cur_pos++;
    return stmt;
}

static Node *parse_statement(void)
{
    Tok *tok = peek(0);
    Node *stmt;

    if (!tok)
        fail(cur_line, "expected a statement");
    if (tok->kind == TK_KW) {
        const char *word = tok->text;
        if (strcmp(word, "PRINT") == 0) return stmt_print();
        if (strcmp(word, "LET") == 0) return stmt_let();
        if (strcmp(word, "IF") == 0) return stmt_if();
        if (strcmp(word, "GOTO") == 0) return stmt_goto();
        if (strcmp(word, "GOSUB") == 0) return stmt_gosub();
        if (strcmp(word, "RETURN") == 0) {
            stmt = node_new(S_RETURN, cur_line);
            cur_pos++;
            return stmt;
        }
        if (strcmp(word, "ON") == 0) return stmt_on();
        if (strcmp(word, "FOR") == 0) return stmt_for();
        if (strcmp(word, "NEXT") == 0) return stmt_next();
        if (strcmp(word, "DIM") == 0) return stmt_dim();
        if (strcmp(word, "DATA") == 0) return stmt_data();
        if (strcmp(word, "READ") == 0) return stmt_read();
        if (strcmp(word, "RESTORE") == 0) return stmt_restore();
        if (strcmp(word, "REM") == 0) {
            stmt = node_new(S_NOP, cur_line);
            cur_pos = cur_ntok;
            return stmt;
        }
        if (strcmp(word, "END") == 0 || strcmp(word, "STOP") == 0)
            return stmt_end();
        if (strcmp(word, "CLS") == 0) return stmt_cls();
        if (strcmp(word, "TEXT") == 0) return stmt_text();
        if (strcmp(word, "POKE") == 0) return stmt_poke();
        if (strcmp(word, "INPUT") == 0) return stmt_input();
        if (strcmp(word, "GET") == 0) return stmt_get();
        if (strcmp(word, "HIRES") == 0) return stmt_hires();
        if (strcmp(word, "SOUND") == 0) return stmt_sound();
        if (strcmp(word, "PLAY") == 0) return stmt_play();
        if (strcmp(word, "ZAP") == 0) return stmt_nullary(S_ZAP);
        if (strcmp(word, "PING") == 0) return stmt_nullary(S_PING);
        if (strcmp(word, "SHOOT") == 0) return stmt_nullary(S_SHOOT);
        if (strcmp(word, "EXPLODE") == 0) return stmt_nullary(S_EXPLODE);
        if (strcmp(word, "PLOT") == 0) return stmt_plot();
        if (strcmp(word, "DRAW") == 0) return stmt_draw();
        if (strcmp(word, "CIRCLE") == 0) return stmt_circle();
        if (strcmp(word, "CURSET") == 0) return stmt_curset();
        if (strcmp(word, "CURMOV") == 0) return stmt_curmov();
        if (strcmp(word, "PATTERN") == 0) return stmt_pattern();
        if (strcmp(word, "LORES") == 0) return stmt_lores();
        if (strcmp(word, "INVERSE") == 0) return stmt_inverse();
        if (strcmp(word, "CHAR") == 0) return stmt_char();
        if (strcmp(word, "REPEAT") == 0) return stmt_nullary(S_REPEAT);
        if (strcmp(word, "UNTIL") == 0) return stmt_until();
        if (strcmp(word, "DOKE") == 0) return stmt_doke();
        if (strcmp(word, "DEF") == 0) return stmt_def();
        if (strcmp(word, "INK") == 0) return stmt_ink();
        if (strcmp(word, "PAPER") == 0) return stmt_paper();
        if (strcmp(word, "FILL") == 0) return stmt_fill();
        if (strcmp(word, "CALL") == 0) return stmt_call();
        if (strcmp(word, "WAIT") == 0) return stmt_wait();
        if (strcmp(word, "RUN") == 0) return stmt_nullary(S_RUN);
        if (strcmp(word, "NEW") == 0) return stmt_nullary(S_NEW);
        if (strcmp(word, "LIST") == 0) return stmt_nullary(S_LIST);
        if (strcmp(word, "CONT") == 0) return stmt_nullary(S_CONT);
        if (strcmp(word, "LOAD") == 0 || strcmp(word, "SAVE") == 0 ||
            strcmp(word, "CLOAD") == 0 || strcmp(word, "CSAVE") == 0 ||
            strcmp(word, "TRON") == 0 || strcmp(word, "TROFF") == 0)
            fail(cur_line, "%s is not supported by this compiler", word);
    }
    if (tok->kind == TK_IDENT) {
        Node *target;
        cur_pos++;
        target = parse_lvalue_tail(tok->text);
        if (!peek_op("="))
            fail(cur_line, "expected '=' in assignment");
        cur_pos++;
        stmt = node_new(S_ASSIGN, cur_line);
        stmt->x = target;
        stmt->y = parse_expr();
        return stmt;
    }
    fail(cur_line, "cannot start a statement with '%s'", tok->text);
    return NULL;
}

/* -- expressions -------------------------------------------------------- */
static Node *parse_or(void);
static Node *parse_and(void);
static Node *parse_not(void);
static Node *parse_relation(void);
static Node *parse_add(void);
static Node *parse_mul(void);
static Node *parse_pow(void);
static Node *parse_unary(void);
static Node *parse_atom(void);

static Node *binop(const char *op, Node *left, Node *right)
{
    Node *node = node_new(N_BINOP, cur_line);
    node->name = xstrdup(op);
    node->x = left;
    node->y = right;
    return node;
}

static Node *parse_expr(void)
{
    return parse_or();
}

static Node *parse_or(void)
{
    Node *left = parse_and();
    while (accept_kw("OR"))
        left = binop("OR", left, parse_and());
    return left;
}

static Node *parse_and(void)
{
    Node *left = parse_not();
    while (accept_kw("AND"))
        left = binop("AND", left, parse_not());
    return left;
}

static Node *parse_not(void)
{
    if (accept_kw("NOT")) {
        Node *node = node_new(N_UNOP, cur_line);
        node->name = xstrdup("NOT");
        node->x = parse_not();
        return node;
    }
    return parse_relation();
}

static int is_comparison(const char *text)
{
    return strcmp(text, "=") == 0 || strcmp(text, "<>") == 0 ||
           strcmp(text, "<=") == 0 || strcmp(text, ">=") == 0 ||
           strcmp(text, "<") == 0 || strcmp(text, ">") == 0;
}

static Node *parse_relation(void)
{
    Node *left = parse_add();
    Tok *tok = peek(0);
    if (tok && tok->kind == TK_OP && is_comparison(tok->text)) {
        cur_pos++;
        return binop(tok->text, left, parse_add());
    }
    return left;
}

static Node *parse_add(void)
{
    Node *left = parse_mul();
    while (peek(0) && peek(0)->kind == TK_OP &&
           (strcmp(peek(0)->text, "+") == 0 || strcmp(peek(0)->text, "-") == 0)) {
        char op[2];
        op[0] = peek(0)->text[0];
        op[1] = 0;
        cur_pos++;
        left = binop(op, left, parse_mul());
    }
    return left;
}

static Node *parse_mul(void)
{
    Node *left = parse_pow();
    while (1) {
        Tok *tok = peek(0);
        if (!tok)
            break;
        if (tok->kind == TK_OP &&
            (strcmp(tok->text, "*") == 0 || strcmp(tok->text, "/") == 0)) {
            char op[2];
            op[0] = tok->text[0];
            op[1] = 0;
            cur_pos++;
            left = binop(op, left, parse_pow());
        } else if (tok->kind == TK_KW && strcmp(tok->text, "MOD") == 0) {
            cur_pos++;
            left = binop("MOD", left, parse_pow());
        } else {
            break;
        }
    }
    return left;
}

static Node *parse_pow(void)
{
    Node *left = parse_unary();
    while (peek(0) && peek(0)->kind == TK_OP &&
           strcmp(peek(0)->text, "^") == 0) {
        cur_pos++;
        left = binop("^", left, parse_unary());
    }
    return left;
}

static Node *parse_unary(void)
{
    Tok *tok = peek(0);
    if (tok && tok->kind == TK_OP &&
        (strcmp(tok->text, "+") == 0 || strcmp(tok->text, "-") == 0)) {
        Node *node = node_new(N_UNOP, cur_line);
        node->name = xstrdup(tok->text);
        cur_pos++;
        node->x = parse_unary();
        return node;
    }
    return parse_atom();
}

static Node *parse_atom(void)
{
    Tok *tok = take();

    if (tok->kind == TK_NUM) {
        Node *node = node_new(N_NUM, cur_line);
        node->num = strtod(tok->text, NULL);
        return node;
    }
    if (tok->kind == TK_STR) {
        Node *node = node_new(N_STR, cur_line);
        node->str = xstrdup(tok->text);
        return node;
    }
    if (tok->kind == TK_PUNCT && strcmp(tok->text, "(") == 0) {
        Node *expr = parse_expr();
        expect_punct(")");
        return expr;
    }
    if (tok->kind == TK_KW && strcmp(tok->text, "FN") == 0) {
        Node *node;
        Tok *name = take();
        if (name->kind != TK_IDENT)
            fail(cur_line, "expected a function name after FN");
        expect_punct("(");
        node = node_new(N_FNCALL, cur_line);
        node->name = xstrdup(name->text);
        if (!peek_punct(")")) {
            node_add(node, parse_expr());
            while (accept_punct(","))
                node_add(node, parse_expr());
        }
        expect_punct(")");
        return node;
    }
    if (tok->kind == TK_KW) {
        Node *node = node_new(N_FUNC, cur_line);
        node->name = xstrdup(tok->text);
        if (strcmp(tok->text, "PI") == 0 || strcmp(tok->text, "KEY$") == 0 ||
            strcmp(tok->text, "TRUE") == 0 || strcmp(tok->text, "FALSE") == 0)
            return node;
        expect_punct("(");
        if (!peek_punct(")")) {
            node_add(node, parse_expr());
            while (accept_punct(","))
                node_add(node, parse_expr());
        }
        expect_punct(")");
        return node;
    }
    if (tok->kind == TK_IDENT) {
        return parse_lvalue_tail(tok->text);
    }
    fail(cur_line, "expected an expression, found '%s'", tok->text);
    return NULL;
}

/* -- program ------------------------------------------------------------ */
Program parse(Source *src)
{
    Program program;
    int i, j, cap = 0;

    program.lines = NULL;
    program.nlines = 0;

    for (i = 0; i < src->nlines; i++) {
        SrcLine *line = &src->lines[i];
        if (line->number < 0 || line->number > 63999)
            fail(line->number, "line number out of range");
        for (j = 0; j < program.nlines; j++)
            if (program.lines[j].number == line->number)
                fail(line->number, "duplicate line number");

        cur_toks = line->toks;
        cur_ntok = line->ntok;
        cur_pos = 0;
        cur_line = line->number;

        if (program.nlines == cap) {
            cap = cap ? cap * 2 : 32;
            program.lines = xrealloc(program.lines,
                                     sizeof(BLine) * (size_t)cap);
        }
        program.lines[program.nlines].number = line->number;
        program.lines[program.nlines].stmts =
            parse_block(&program.lines[program.nlines].nstmts, 1);
        program.nlines++;
    }
    if (!program.nlines)
        fail(-1, "empty program");
    return program;
}
