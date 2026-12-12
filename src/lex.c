/* Memory helpers, string buffers, diagnostics and the BASIC tokeniser. */
#include "oc.h"

/* -- memory ------------------------------------------------------------- */
void *xmalloc(size_t size)
{
    void *ptr = malloc(size ? size : 1);
    if (!ptr) {
        fprintf(stderr, "oc: out of memory\n");
        exit(1);
    }
    return ptr;
}

void *xrealloc(void *ptr, size_t size)
{
    void *out = realloc(ptr, size ? size : 1);
    if (!out) {
        fprintf(stderr, "oc: out of memory\n");
        exit(1);
    }
    return out;
}

char *xstrdup(const char *text)
{
    size_t len = strlen(text);
    char *out = xmalloc(len + 1);
    memcpy(out, text, len + 1);
    return out;
}

char *xstrndup(const char *text, size_t len)
{
    char *out = xmalloc(len + 1);
    memcpy(out, text, len);
    out[len] = 0;
    return out;
}

/* -- string buffer ------------------------------------------------------ */
void buf_init(Buf *buf)
{
    buf->data = xmalloc(64);
    buf->data[0] = 0;
    buf->len = 0;
    buf->cap = 64;
}

void buf_free(Buf *buf)
{
    free(buf->data);
    buf->data = NULL;
    buf->len = buf->cap = 0;
}

void buf_reserve(Buf *buf, size_t extra)
{
    if (buf->len + extra + 1 <= buf->cap)
        return;
    while (buf->len + extra + 1 > buf->cap)
        buf->cap *= 2;
    buf->data = xrealloc(buf->data, buf->cap);
}

void buf_addc(Buf *buf, char ch)
{
    buf_reserve(buf, 1);
    buf->data[buf->len++] = ch;
    buf->data[buf->len] = 0;
}

void buf_addn(Buf *buf, const char *text, size_t len)
{
    buf_reserve(buf, len);
    memcpy(buf->data + buf->len, text, len);
    buf->len += len;
    buf->data[buf->len] = 0;
}

void buf_add(Buf *buf, const char *text)
{
    buf_addn(buf, text, strlen(text));
}

void buf_addf(Buf *buf, const char *fmt, ...)
{
    va_list args;
    char temp[2048];
    int written;

    va_start(args, fmt);
    written = vsnprintf(temp, sizeof(temp), fmt, args);
    va_end(args);
    if (written < 0)
        return;
    if ((size_t)written >= sizeof(temp)) {
        char *big = xmalloc((size_t)written + 1);
        va_start(args, fmt);
        vsnprintf(big, (size_t)written + 1, fmt, args);
        va_end(args);
        buf_addn(buf, big, (size_t)written);
        free(big);
        return;
    }
    buf_addn(buf, temp, (size_t)written);
}

char *buf_take(Buf *buf)
{
    char *out = buf->data;
    buf->data = NULL;
    buf->len = buf->cap = 0;
    return out;
}

/* -- errors ------------------------------------------------------------- */
void fail(int line, const char *fmt, ...)
{
    va_list args;
    fflush(stdout);
    if (line >= 0)
        fprintf(stderr, "oc: error: line %d: ", line);
    else
        fprintf(stderr, "oc: error: ");
    va_start(args, fmt);
    vfprintf(stderr, fmt, args);
    va_end(args);
    fprintf(stderr, "\n");
    exit(1);
}

void fail_asm(int line, const char *fmt, ...)
{
    va_list args;
    fflush(stdout);
    fprintf(stderr, "oc: internal assembler error: ");
    if (line > 0)
        fprintf(stderr, "line %d: ", line);
    va_start(args, fmt);
    vfprintf(stderr, fmt, args);
    va_end(args);
    fprintf(stderr, "\n");
    exit(1);
}

/* -- keyword table ------------------------------------------------------ */
static const char *const STATEMENT_KEYWORDS[] = {
    "PRINT", "LET", "IF", "THEN", "ELSE", "GOTO", "GOSUB", "RETURN", "ON",
    "FOR", "TO", "STEP", "NEXT", "REPEAT", "UNTIL", "DIM", "DATA", "READ",
    "RESTORE", "REM",
    "END", "STOP", "CLS", "TEXT", "POKE", "DOKE", "DEF", "FN", "CALL",
    "WAIT",
    "INPUT", "HIRES", "LORES", "PLOT", "DRAW", "CIRCLE", "CURSET", "CURMOV",
    "PATTERN", "CHAR", "INVERSE", "SOUND", "PLAY", "INK",
    "PAPER", "LOAD", "SAVE", "CLOAD", "CSAVE", "NEW", "RUN", "LIST",
    "GET", "CONT", "TRON", "TROFF", "SHOOT", "ZAP", "PING", "EXPLODE",
    "FILL",
    NULL
};

static const char *const FUNCTION_KEYWORDS[] = {
    "ABS", "SGN", "INT", "SQR", "RND", "PEEK", "DEEK", "LEN", "ASC", "CHR$",
    "STR$", "HEX$",
    "VAL", "LEFT$", "MID$", "RIGHT$", "TAB", "SPC", "KEY$", "FRE", "POS",
    "SIN", "COS", "TAN", "ATN", "EXP", "LOG", "PI", "TRUE", "FALSE", "EOF",
    "SCRN$", "POINT",
    NULL
};

static const char *const OPERATOR_KEYWORDS[] = { "AND", "OR", "NOT", "MOD", NULL };

#define MAX_KEYWORDS 200

static char *g_keywords[MAX_KEYWORDS];
static int g_nkeywords;

static int keyword_cmp(const void *a, const void *b)
{
    const char *left = *(const char *const *)a;
    const char *right = *(const char *const *)b;
    size_t len_left = strlen(left);
    size_t len_right = strlen(right);
    if (len_left != len_right)
        return len_left > len_right ? -1 : 1;
    return strcmp(left, right);
}

static void init_keywords(void)
{
    const char *const *lists[] = { STATEMENT_KEYWORDS, FUNCTION_KEYWORDS,
                                   OPERATOR_KEYWORDS, NULL };
    int index, i, j;

    if (g_nkeywords)
        return;
    for (index = 0; lists[index]; index++) {
        for (i = 0; lists[index][i]; i++) {
            if (g_nkeywords >= MAX_KEYWORDS) {
                fprintf(stderr, "oc: too many keywords\n");
                exit(1);
            }
            g_keywords[g_nkeywords++] = (char *)lists[index][i];
        }
    }
    /* duplicate entries are harmless; the lookup is a plain scan */
    for (i = 0; i < g_nkeywords; i++)
        for (j = i + 1; j < g_nkeywords; j++)
            if (strcmp(g_keywords[i], g_keywords[j]) == 0)
                g_keywords[j] = g_keywords[i];
    qsort(g_keywords, (size_t)g_nkeywords, sizeof(g_keywords[0]), keyword_cmp);
}

static int raw_is_keyword(const char *word)
{
    int i;
    for (i = 0; i < g_nkeywords; i++)
        if (strcmp(g_keywords[i], word) == 0)
            return 1;
    return 0;
}

int is_keyword(const char *word)
{
    init_keywords();
    return raw_is_keyword(word);
}

/* -- identifier classification ------------------------------------------ */
typedef struct {
    TokKind kind;
    char *text;
} Piece;

/* The keywords that may be followed by a digit without being split off, so
 * that FNS(2), CHR$(65) and TAB(3) keep their argument. */
static int digit_friendly(const char *keyword)
{
    static const char *const words[] = { "FN", "CHR$", "STR$", "LEFT$",
                                         "MID$", "RIGHT$", "TAB", "SPC", NULL };
    int i;
    for (i = 0; words[i]; i++)
        if (strcmp(words[i], keyword) == 0)
            return 1;
    return 0;
}

static int is_ident_char(char ch)
{
    return isalnum((unsigned char)ch) || ch == '_' || ch == '$';
}

static int is_ident_start(char ch)
{
    return isalpha((unsigned char)ch) || ch == '_';
}

/* Returns the number of pieces, or -1 when the word cannot be used. */
static int classifier(const char *word, Piece *out, int max, int depth)
{
    char upper[256];
    size_t len, i;
    int count = 0;
    const char *rest = upper;

    if (depth > 8 || strlen(word) >= sizeof(upper))
        return -1;
    len = strlen(word);
    for (i = 0; i < len; i++)
        upper[i] = (char)toupper((unsigned char)word[i]);
    upper[len] = 0;

    while (*rest) {
        if (raw_is_keyword(rest)) {
            if (count >= max)
                return -1;
            out[count].kind = TK_KW;
            out[count].text = xstrdup(rest);
            return count + 1;
        }
        {
            const char *matched = NULL;
            size_t rest_len = strlen(rest);
            int k;
            for (k = 0; k < g_nkeywords; k++) {
                size_t klen = strlen(g_keywords[k]);
                if (klen < rest_len && strncmp(rest, g_keywords[k], klen) == 0) {
                    char following = rest[klen];
                    if (digit_friendly(g_keywords[k]) &&
                        isdigit((unsigned char)following))
                        continue;
                    matched = g_keywords[k];
                    break;
                }
            }
            if (!matched)
                break;
            if (count >= max)
                return -1;
            out[count].kind = TK_KW;
            out[count].text = xstrdup(matched);
            count++;
            rest += strlen(matched);
        }
    }

    if (*rest) {
        if (count) {
            if (isdigit((unsigned char)rest[0])) {
                char number[64];
                size_t n = 0;
                while (rest[n] && (isdigit((unsigned char)rest[n]) ||
                                   rest[n] == '.')) {
                    if (n + 1 >= sizeof(number))
                        return -1;
                    number[n] = rest[n];
                    n++;
                }
                number[n] = 0;
                rest += n;
                if (*rest)
                    return -1;
                if (count >= max)
                    return -1;
                out[count].kind = TK_NUM;
                out[count].text = xstrdup(number);
                return count + 1;
            }
            if (*rest == '$')
                return -1;
            {
                Piece more[16];
                int got = classifier(rest, more, 16, depth + 1);
                int j;
                if (got < 0 || count + got > max)
                    return -1;
                for (j = 0; j < got; j++)
                    out[count + j] = more[j];
                return count + got;
            }
        }
        if (word[len - 1] == '$') {
            size_t j;
            if (len < 2 || !isalpha((unsigned char)word[0]))
                return -1;
            for (j = 0; j + 1 < len; j++)
                if (!isalnum((unsigned char)word[j]) && word[j] != '_')
                    return -1;
            out[0].kind = TK_IDENT;
            out[0].text = xstrdup(word);
            return 1;
        }
        if (!isalpha((unsigned char)word[0]))
            return -1;
        for (i = 0; i < len; i++)
            if (!isalnum((unsigned char)word[i]) && word[i] != '_')
                return -1;
        out[0].kind = TK_IDENT;
        out[0].text = xstrdup(word);
        return 1;
    }
    if (!count)
        return -1;
    return count;
}

/* -- tokeniser ---------------------------------------------------------- */
typedef struct {
    Tok *toks;
    int ntok;
    int cap;
} TokList;

static void tok_push(TokList *list, TokKind kind, const char *text, int line,
                     int column)
{
    if (list->ntok == list->cap) {
        list->cap = list->cap ? list->cap * 2 : 16;
        list->toks = xrealloc(list->toks, sizeof(Tok) * (size_t)list->cap);
    }
    list->toks[list->ntok].kind = kind;
    list->toks[list->ntok].text = xstrdup(text);
    list->toks[list->ntok].line = line;
    list->toks[list->ntok].column = column;
    list->ntok++;
}

static void tokenize_line(const char *text, int number, TokList *out)
{
    size_t pos = 0;
    size_t length = strlen(text);

    while (pos < length) {
        char ch = text[pos];
        if (ch == ' ' || ch == '\t') {
            pos++;
            continue;
        }
        if (ch == '\'')
            break;
        if (ch == '"') {
            Buf value;
            size_t end = pos + 1;
            int closed = 0;
            buf_init(&value);
            while (end < length) {
                if (text[end] == '"') {
                    if (end + 1 < length && text[end + 1] == '"') {
                        buf_addc(&value, '"');
                        end += 2;
                        continue;
                    }
                    closed = 1;
                    break;
                }
                buf_addc(&value, text[end]);
                end++;
            }
            if (!closed)
                fail(number, "unterminated string");
            tok_push(out, TK_STR, value.data, number, (int)pos);
            buf_free(&value);
            pos = end + 1;
            continue;
        }
        if (isdigit((unsigned char)ch) ||
            (ch == '.' && pos + 1 < length && isdigit((unsigned char)text[pos + 1]))) {
            size_t start = pos;
            int seen_dot = 0;
            while (pos < length &&
                   (isdigit((unsigned char)text[pos]) || text[pos] == '.')) {
                if (text[pos] == '.') {
                    if (seen_dot)
                        break;
                    seen_dot = 1;
                }
                pos++;
            }
            if (pos < length && (text[pos] == 'E' || text[pos] == 'e')) {
                size_t look = pos + 1;
                if (look < length && (text[look] == '+' || text[look] == '-'))
                    look++;
                if (look < length && isdigit((unsigned char)text[look])) {
                    pos = look;
                    while (pos < length && isdigit((unsigned char)text[pos]))
                        pos++;
                }
            }
            {
                char *number_text = xstrndup(text + start, pos - start);
                tok_push(out, TK_NUM, number_text, number, (int)start);
                free(number_text);
            }
            continue;
        }
        if (ch == '$' && pos + 1 < length && isxdigit((unsigned char)text[pos + 1])) {
            size_t start = pos;
            char *digits;
            long value;
            char buffer[32];
            pos++;
            while (pos < length && isxdigit((unsigned char)text[pos]))
                pos++;
            digits = xstrndup(text + start + 1, pos - start - 1);
            value = strtol(digits, NULL, 16);
            free(digits);
            snprintf(buffer, sizeof(buffer), "%ld", value);
            tok_push(out, TK_NUM, buffer, number, (int)start);
            continue;
        }
        if (ch == '&' && pos + 1 < length &&
            (text[pos + 1] == 'H' || text[pos + 1] == 'h')) {
            size_t start = pos;
            char *digits;
            long value;
            char buffer[32];
            pos += 2;
            while (pos < length && isxdigit((unsigned char)text[pos]))
                pos++;
            if (pos == start + 2)
                fail(number, "bad hex constant");
            digits = xstrndup(text + start + 2, pos - start - 2);
            value = strtol(digits, NULL, 16);
            free(digits);
            snprintf(buffer, sizeof(buffer), "%ld", value);
            tok_push(out, TK_NUM, buffer, number, (int)start);
            continue;
        }
        if (is_ident_start(ch)) {
            size_t start = pos;
            char *word;
            Piece pieces[16];
            int got, i;
            while (pos < length && is_ident_char(text[pos]))
                pos++;
            word = xstrndup(text + start, pos - start);
            got = classifier(word, pieces, 16, 0);
            if (got < 0)
                fail(number, "unknown name '%s'", word);
            free(word);
            for (i = 0; i < got; i++) {
                int is_rem = pieces[i].kind == TK_KW &&
                             strcmp(pieces[i].text, "REM") == 0;
                tok_push(out, pieces[i].kind, pieces[i].text, number, (int)start);
                free(pieces[i].text);
                if (is_rem)
                    goto done;
            }
            continue;
        }
        if (ch == '?') {
            tok_push(out, TK_KW, "PRINT", number, (int)pos);
            pos++;
            continue;
        }
        if (pos + 1 < length) {
            char pair[3] = { ch, text[pos + 1], 0 };
            if (strcmp(pair, "<>") == 0 || strcmp(pair, "<=") == 0 ||
                strcmp(pair, ">=") == 0) {
                tok_push(out, TK_OP, pair, number, (int)pos);
                pos += 2;
                continue;
            }
        }
        if (strchr("+-*/^=<>", ch)) {
            char single[2] = { ch, 0 };
            tok_push(out, TK_OP, single, number, (int)pos);
            pos++;
            continue;
        }
        if (strchr(";:,()", ch)) {
            char single[2] = { ch, 0 };
            tok_push(out, TK_PUNCT, single, number, (int)pos);
            pos++;
            continue;
        }
        {
            char shown[2] = { ch, 0 };
            fail(number, "unexpected character '%s'", shown);
        }
    }
done:
    return;
}

Source lex(const char *text)
{
    Source src;
    const char *cursor = text;
    int cap = 0;

    init_keywords();
    src.lines = NULL;
    src.nlines = 0;

    while (*cursor) {
        const char *end = strchr(cursor, '\n');
        size_t raw_len = end ? (size_t)(end - cursor) : strlen(cursor);
        char *raw = xstrndup(cursor, raw_len);
        char *line = raw;
        size_t len;
        int number = 0;
        int digits = 0;
        TokList list = { NULL, 0, 0 };

        /* strip surrounding whitespace */
        while (*line && isspace((unsigned char)*line))
            line++;
        len = strlen(line);
        while (len && isspace((unsigned char)line[len - 1]))
            line[--len] = 0;

        if (len) {
            size_t pos = 0;
            while (line[pos] && isdigit((unsigned char)line[pos])) {
                number = number * 10 + (line[pos] - '0');
                pos++;
                digits = 1;
            }
            if (!digits) {
                free(raw);
                fail(-1, "missing line number in '%s'", line);
            }
            if (line[pos]) {
                char *rest = line + pos;
                while (*rest && isspace((unsigned char)*rest))
                    rest++;
                if (*rest)
                    tokenize_line(rest, number, &list);
            }
        } else {
            /* blank lines are not program lines */
            free(raw);
            if (!end)
                break;
            cursor = end + 1;
            continue;
        }

        if (src.nlines == cap) {
            cap = cap ? cap * 2 : 32;
            src.lines = xrealloc(src.lines, sizeof(SrcLine) * (size_t)cap);
        }
        src.lines[src.nlines].number = number;
        src.lines[src.nlines].toks = list.toks;
        src.lines[src.nlines].ntok = list.ntok;
        src.nlines++;
        free(raw);

        if (!end)
            break;
        cursor = end + 1;
    }
    return src;
}
