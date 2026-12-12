/* oc - an Oric BASIC cross compiler.
 *
 * Shared declarations: memory helpers, string buffers, the token stream and
 * the AST.  See lex.c, parse.c, gen.c, asm.c and main.c.
 */
#ifndef OC_H
#define OC_H

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ORG 0x0500
#define IMAGE_LIMIT 0xB200
#define HIRES_LIMIT 0xA000

/* -- memory ------------------------------------------------------------- */
void *xmalloc(size_t size);
void *xrealloc(void *ptr, size_t size);
char *xstrdup(const char *text);
char *xstrndup(const char *text, size_t len);

/* -- string buffer ------------------------------------------------------ */
typedef struct {
    char *data;
    size_t len;
    size_t cap;
} Buf;

void buf_init(Buf *buf);
void buf_free(Buf *buf);
void buf_reserve(Buf *buf, size_t extra);
void buf_addc(Buf *buf, char ch);
void buf_add(Buf *buf, const char *text);
void buf_addn(Buf *buf, const char *text, size_t len);
void buf_addf(Buf *buf, const char *fmt, ...);
char *buf_take(Buf *buf);

/* -- errors ------------------------------------------------------------- */
/* Both print to stderr and exit; `fail` prefixes "line N: ". */
void fail(int line, const char *fmt, ...);
void fail_asm(int line, const char *fmt, ...);

/* -- lexer -------------------------------------------------------------- */
typedef enum {
    TK_NUM,
    TK_STR,
    TK_IDENT,
    TK_KW,
    TK_OP,
    TK_PUNCT
} TokKind;

typedef struct {
    TokKind kind;
    char *text;
    int line;
    int column;
} Tok;

typedef struct {
    int number;
    Tok *toks;
    int ntok;
} SrcLine;

typedef struct {
    SrcLine *lines;
    int nlines;
} Source;

Source lex(const char *text);
int is_keyword(const char *word);

/* -- AST ---------------------------------------------------------------- */
typedef enum {
    /* expressions */
    N_NUM,
    N_STR,
    N_VAR,
    N_ARRAY,
    N_BINOP,
    N_UNOP,
    N_FUNC,
    N_FNCALL,
    /* statements */
    S_ASSIGN,
    S_PRINT,
    S_IF,
    S_GOTO,
    S_GOSUB,
    S_RETURN,
    S_ON,
    S_FOR,
    S_NEXT,
    S_REPEAT,
    S_UNTIL,
    S_DIM,
    S_DATA,
    S_READ,
    S_RESTORE,
    S_END,
    S_CLS,
    S_POKE,
    S_DOKE,
    S_DEF,
    S_INPUT,
    S_GET,
    S_HIRES,
    S_SOUND,
    S_PLAY,
    S_ZAP,
    S_PING,
    S_SHOOT,
    S_EXPLODE,
    S_PLOT,
    S_DRAW,
    S_CIRCLE,
    S_CURSET,
    S_CURMOV,
    S_PATTERN,
    S_INVERSE,
    S_LORES,
    S_CHAR,
    S_TEXT,
    S_NOP,
    S_INK,
    S_PAPER,
    S_FILL,
    S_CALL,
    S_WAIT,
    S_RUN,
    S_NEW,
    S_LIST,
    S_CONT,
    /* helpers used inside statements */
    N_DDIM,     /* one DIM entry: name + kids = dimensions */
    N_DITEM,    /* one DATA item: flag 0 = number in num, 1 = string in str */
    N_WAITARG   /* unused */
} NodeType;

typedef struct Node Node;

struct Node {
    NodeType type;
    int line;
    double num;
    char *name;
    char *str;
    Node *x, *y, *z;
    Node **kids;
    int nkids;
    Node **kids2;
    int nkids2;
    char *seps;
    int nseps;
    int *nums;
    int nnums;
    int flag;
};

Node *node_new(NodeType type, int line);
void node_add(Node *parent, Node *child);
void node_add_kids2(Node *parent, Node *child);
void node_add_num(Node *parent, int value);

typedef struct {
    int number;
    Node **stmts;
    int nstmts;
} BLine;

typedef struct {
    BLine *lines;
    int nlines;
} Program;

Program parse(Source *src);

/* -- code generation ---------------------------------------------------- */
Buf *generate(Program *program, int hires, int heap_hi, int heap_lo);

/* -- assembler and tape ------------------------------------------------- */
typedef struct {
    char *name;
    int value;
} Sym;

typedef struct {
    unsigned char *code;
    int size;
    Sym *syms;
    int nsyms;
} AsmResult;

AsmResult assemble_text(const char *source, int org);
int symbol_lookup(AsmResult *result, const char *name);

int build_tap(const char *name, const unsigned char *data, int size, int start,
              int autorun, Buf *out);

#endif
