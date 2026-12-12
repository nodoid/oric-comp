/* 6502 code generation: AST to assembly text. */
#include "oc.h"
#include <math.h>

extern const char *RUNTIME_ASM;
extern const char *MATH_ASM;
extern const char *EXT_ASM;

/* -- tables ------------------------------------------------------------- */
typedef struct {
    char *name;
    char *label;
} Scalar;

typedef struct {
    char *name;
    int dims[2];
    int ndims;
} ArrayDef;

typedef struct {
    char *text;
    char *label;
} Literal;

typedef struct {
    int line;
    int kind;       /* 0 number, 1 string */
    int value;      /* fixed point for numbers */
    char *label;    /* literal label for strings */
} DataItem;

typedef struct {
    int line;
    char *label;
} DataLine;

typedef struct {
    char *name;
    Node *def;
} FnDef;

typedef struct {
    char *done;
    char *var;
} ForFrame;

typedef struct {
    int target;
    int line;
} Jump;

/* One entry of rt_pair_table: the source and destination of a repeated
   payload copy, or the four bytes of a repeated constant.  The width of a
   copy is chosen by rt_copy2/rt_copy4 at the call. */
typedef struct {
    char *src;
    char *dst;
    unsigned char bytes[4];
    int is_const;
} CopyPair;

typedef struct {
    Buf text;
    int counter;
    int depth;
    int uses_math;
    int uses_ext;

    Scalar *scalars;
    int nscalars, capscalars;

    ArrayDef *arrays;
    int narrays, caparrays;

    Literal *literals;
    int nliterals, capliterals;

    DataItem *data;
    int ndata, capdata;

    DataLine *data_lines;
    int ndata_lines, capdata_lines;

    FnDef *functions;
    int nfunctions, capfunctions;

    char **param_vars;
    int nparam_vars, capparam_vars;

    struct {
        char *name;
        char *label;
    } param_map[32];
    int nparam_map;

    ForFrame for_stack[32];
    int nfor;

    /* Labels of the RPEn loops that are still open, with the line each one
       started on so an unterminated REPEAT can name it. */
    char *repeat_stack[32];
    int repeat_lines[32];
    int nrepeat;

    Jump *jumps;
    int njumps, capjumps;

    CopyPair *pairs;
    int npairs, cappairs;

    Program *program;
} Gen;

/* -- small helpers ------------------------------------------------------ */
static long python_round(double value)
{
    double floor_value = floor(value);
    double diff = value - floor_value;
    if (diff > 0.5)
        return (long)floor_value + 1;
    if (diff < 0.5)
        return (long)floor_value;
    return ((long)floor_value % 2) == 0 ? (long)floor_value
                                        : (long)floor_value + 1;
}

static unsigned int fixed(double value)
{
    long long result = (long long)python_round(value * 65536.0);
    if (result > 0x7FFFFFFFLL)
        result -= 0x100000000LL;
    if (result < -0x80000000LL || result > 0x7FFFFFFFLL)
        fail(-1, "number is outside the 16.16 range");
    return (unsigned int)result;
}

static void emit(Gen *gen, const char *fmt, ...)
{
    va_list args;
    char temp[1024];
    va_start(args, fmt);
    vsnprintf(temp, sizeof(temp), fmt, args);
    va_end(args);
    buf_add(&gen->text, "        ");
    buf_add(&gen->text, temp);
    buf_addc(&gen->text, '\n');
}

static void raw(Gen *gen, const char *text)
{
    buf_add(&gen->text, text);
    buf_addc(&gen->text, '\n');
}

static void label(Gen *gen, const char *name)
{
    buf_add(&gen->text, name);
    buf_add(&gen->text, ":\n");
}

static char *new_label(Gen *gen, const char *prefix)
{
    char buffer[64];
    gen->counter++;
    snprintf(buffer, sizeof(buffer), "%s_%d", prefix, gen->counter);
    return xstrdup(buffer);
}

/* pair_index: the rt_pair_table slot for this copy, adding it if new.
   Returns -1 when the table is full, and the caller then copies inline. */
static int pair_index(Gen *gen, const char *source, const char *dest)
{
    int i;
    for (i = 0; i < gen->npairs; i++) {
        CopyPair *pair = &gen->pairs[i];
        if (!pair->is_const && strcmp(pair->src, source) == 0 &&
            strcmp(pair->dst, dest) == 0)
            return i;
    }
    if (gen->npairs >= 250)
        return -1;
    if (gen->npairs == gen->cappairs) {
        gen->cappairs = gen->cappairs ? gen->cappairs * 2 : 16;
        gen->pairs = xrealloc(gen->pairs,
                              sizeof(CopyPair) * (size_t)gen->cappairs);
    }
    gen->pairs[gen->npairs].src = xstrdup(source);
    gen->pairs[gen->npairs].dst = xstrdup(dest);
    gen->pairs[gen->npairs].is_const = 0;
    return gen->npairs++;
}

/* const_index: the rt_pair_table slot holding this four byte constant,
   adding it if new.  -1 means the table is full and the caller loads the
   constant inline. */
static int const_index(Gen *gen, unsigned int word)
{
    int i;
    unsigned char bytes[4];
    bytes[0] = (unsigned char)(word & 0xFF);
    bytes[1] = (unsigned char)((word >> 8) & 0xFF);
    bytes[2] = (unsigned char)((word >> 16) & 0xFF);
    bytes[3] = (unsigned char)((word >> 24) & 0xFF);
    for (i = 0; i < gen->npairs; i++) {
        CopyPair *pair = &gen->pairs[i];
        if (pair->is_const && memcmp(pair->bytes, bytes, 4) == 0)
            return i;
    }
    if (gen->npairs >= 250)
        return -1;
    if (gen->npairs == gen->cappairs) {
        gen->cappairs = gen->cappairs ? gen->cappairs * 2 : 16;
        gen->pairs = xrealloc(gen->pairs,
                              sizeof(CopyPair) * (size_t)gen->cappairs);
    }
    gen->pairs[gen->npairs].src = NULL;
    gen->pairs[gen->npairs].dst = NULL;
    memcpy(gen->pairs[gen->npairs].bytes, bytes, 4);
    gen->pairs[gen->npairs].is_const = 1;
    return gen->npairs++;
}

static void copy_mem(Gen *gen, const char *source, const char *dest, int count)
{
    int i, index;
    /* Two and four byte payload copies go through rt_copy2/rt_copy4: the
       address pair lives in rt_pair_table and the site loads its index into
       X, which indexes the table's parallel arrays without scaling. */
    if (count == 2 || count == 4) {
        index = pair_index(gen, source, dest);
        if (index >= 0) {
            emit(gen, "ldx #%d", index);
            emit(gen, "jsr rt_copy%d", count);
            return;
        }
    }
    if (count == 4) {
        char *loop = new_label(gen, "cp");
        emit(gen, "ldx #3");
        label(gen, loop);
        emit(gen, "lda %s,x", source);
        emit(gen, "sta %s,x", dest);
        emit(gen, "dex");
        emit(gen, "bpl %s", loop);
        free(loop);
        return;
    }
    for (i = 0; i < count; i++)
        emit(gen, "lda %s+%d", source, i),
            emit(gen, "sta %s+%d", dest, i);
}

static void load_fp(Gen *gen, double value)
{
    unsigned int word = fixed(value);
    int i, index;
    /* The two constants worth a call of their own: no immediate operands and
       shorter than the inline pair-per-byte loads. */
    if (word == 0) {
        emit(gen, "jsr rt_fp_zero");
        return;
    }
    if (word == fixed(1.0)) {
        emit(gen, "jsr rt_fp_one");
        return;
    }
    /* Everything else comes out of rt_pair_table, which already holds the
       three byte and non-trivial constants of the program. */
    index = const_index(gen, word);
    if (index >= 0) {
        emit(gen, "ldx #%d", index);
        emit(gen, "jsr rt_const_ra");
        return;
    }
    /* Whole numbers have a zero fraction, so the low two bytes can be
       cleared once instead of loaded twice. */
    if ((word & 0xFFFFu) == 0) {
        emit(gen, "lda #0");
        emit(gen, "sta rt_ra");
        emit(gen, "sta rt_ra+1");
        if ((word >> 16) == 0) {
            emit(gen, "sta rt_ra+2");
            emit(gen, "sta rt_ra+3");
            return;
        }
        emit(gen, "lda #$%02X", (word >> 16) & 0xFF);
        emit(gen, "sta rt_ra+2");
        emit(gen, "lda #$%02X", (word >> 24) & 0xFF);
        emit(gen, "sta rt_ra+3");
        return;
    }
    for (i = 0; i < 4; i++) {
        emit(gen, "lda #$%02X", (word >> (8 * i)) & 0xFF);
        emit(gen, "sta rt_ra+%d", i);
    }
}

static void set_bool(Gen *gen, int comparison)
{
    char *true_label = new_label(gen, "BT");
    char *set_label = new_label(gen, "BS");
    emit(gen, "cmp #%d", comparison);
    emit(gen, "bne %s", true_label);
    emit(gen, "lda #1");
    emit(gen, "jmp %s", set_label);
    label(gen, true_label);
    emit(gen, "lda #0");
    label(gen, set_label);
    emit(gen, "jsr rt_set_bool");
}

/* -- symbols ------------------------------------------------------------ */
static char *label_for(const char *name)
{
    char *out = xstrdup(name);
    char *pos;
    size_t i;
    for (i = 0; i < strlen(out); i++)
        out[i] = (char)toupper((unsigned char)out[i]);
    /* replace $ and % (single character substitutions) */
    for (pos = out; *pos; pos++) {
        if (*pos == '$') {
            *pos = '_';
            /* _s inserted: rebuild */
        }
    }
    {
        Buf fixed_name;
        buf_init(&fixed_name);
        for (i = 0; i < strlen(out); i++) {
            if (out[i] == '_' && name[i] == '$')
                buf_add(&fixed_name, "_s");
            else if (name[i] == '%')
                buf_add(&fixed_name, "_i");
            else
                buf_addc(&fixed_name, out[i]);
        }
        free(out);
        return buf_take(&fixed_name);
    }
}

static char *scalar(Gen *gen, const char *name)
{
    int i;
    for (i = 0; i < gen->nscalars; i++)
        if (strcmp(gen->scalars[i].name, name) == 0)
            return gen->scalars[i].label;
    if (gen->nscalars == gen->capscalars) {
        gen->capscalars = gen->capscalars ? gen->capscalars * 2 : 32;
        gen->scalars = xrealloc(gen->scalars,
                                sizeof(Scalar) * (size_t)gen->capscalars);
    }
    gen->scalars[gen->nscalars].name = xstrdup(name);
    {
        char buffer[128];
        snprintf(buffer, sizeof(buffer), "v_%s", label_for(name));
        gen->scalars[gen->nscalars].label = xstrdup(buffer);
    }
    return gen->scalars[gen->nscalars++].label;
}

static ArrayDef *array_def(Gen *gen, const char *name)
{
    int i;
    for (i = 0; i < gen->narrays; i++)
        if (strcmp(gen->arrays[i].name, name) == 0)
            return &gen->arrays[i];
    if (gen->narrays == gen->caparrays) {
        gen->caparrays = gen->caparrays ? gen->caparrays * 2 : 16;
        gen->arrays = xrealloc(gen->arrays,
                               sizeof(ArrayDef) * (size_t)gen->caparrays);
    }
    gen->arrays[gen->narrays].name = xstrdup(name);
    gen->arrays[gen->narrays].dims[0] = 10;
    gen->arrays[gen->narrays].ndims = 1;
    return &gen->arrays[gen->narrays++];
}

static char *literal(Gen *gen, const char *text)
{
    int i;
    for (i = 0; i < gen->nliterals; i++)
        if (strcmp(gen->literals[i].text, text) == 0)
            return gen->literals[i].label;
    if (gen->nliterals == gen->capliterals) {
        gen->capliterals = gen->capliterals ? gen->capliterals * 2 : 16;
        gen->literals = xrealloc(gen->literals,
                                 sizeof(Literal) * (size_t)gen->capliterals);
    }
    gen->literals[gen->nliterals].text = xstrdup(text);
    {
        char buffer[32];
        snprintf(buffer, sizeof(buffer), "s_%d", gen->nliterals);
        gen->literals[gen->nliterals].label = xstrdup(buffer);
    }
    return gen->literals[gen->nliterals++].label;
}

static int ends_with_dollar(const char *name)
{
    size_t len = strlen(name);
    return len && name[len - 1] == '$';
}

static int is_string_node(Gen *gen, Node *node)
{
    switch (node->type) {
    case N_STR:
        return 1;
    case N_VAR:
    case N_ARRAY:
        return ends_with_dollar(node->name);
    case N_BINOP:
        if (strcmp(node->name, "+") == 0)
            return is_string_node(gen, node->x) || is_string_node(gen, node->y);
        return 0;
    case N_FUNC: {
        const char *name = node->name;
        return strcmp(name, "CHR$") == 0 || strcmp(name, "STR$") == 0 ||
               strcmp(name, "HEX$") == 0 ||
               strcmp(name, "LEFT$") == 0 || strcmp(name, "MID$") == 0 ||
               strcmp(name, "RIGHT$") == 0 || strcmp(name, "KEY$") == 0 ||
               strcmp(name, "SCRN$") == 0;
    }
    default:
        return 0;
    }
}

/* -- expressions -------------------------------------------------------- */
static void gen_num(Gen *gen, Node *node, int depth);
static void gen_str(Gen *gen, Node *node, int depth);

static char *param_label(const char *fn_name, const char *param)
{
    char buffer[256];
    snprintf(buffer, sizeof(buffer), "p_%s_%s", label_for(fn_name),
             label_for(param));
    return xstrdup(buffer);
}

static const char *param_lookup(Gen *gen, const char *name)
{
    int i;
    for (i = 0; i < gen->nparam_map; i++)
        if (strcmp(gen->param_map[i].name, name) == 0)
            return gen->param_map[i].label;
    return NULL;
}

static FnDef *find_function(Gen *gen, const char *name)
{
    int i;
    for (i = 0; i < gen->nfunctions; i++)
        if (strcasecmp(gen->functions[i].name, name) == 0)
            return &gen->functions[i];
    return NULL;
}

static void gen_bounds(Gen *gen, int limit)
{
    char *bad = new_label(gen, "AB");
    char *ok = new_label(gen, "AO");
    emit(gen, "lda rt_ia+1");
    emit(gen, "cmp #>%d", limit);
    emit(gen, "bcc %s", ok);
    emit(gen, "bne %s", bad);
    emit(gen, "lda rt_ia");
    emit(gen, "cmp #<%d", limit);
    emit(gen, "bcc %s", ok);
    label(gen, bad);
    emit(gen, "jmp rt_err_bs");
    label(gen, ok);
}

static int elem_size(Node *node)
{
    return ends_with_dollar(node->name) ? 2 : 4;
}

static void gen_array_address(Gen *gen, Node *node, int depth)
{
    ArrayDef *def = array_def(gen, node->name);
    int size = elem_size(node);
    int base;

    if (node->nkids > 2)
        fail(node->line, "only one and two dimensional arrays are supported");
    if (def->ndims != node->nkids)
        fail(node->line, "array %s has %d dimensions", node->name,
             def->ndims);

    if (def->ndims == 1) {
        gen_num(gen, node->kids[0], depth);
        emit(gen, "jsr rt_fp_to_int");
        gen_bounds(gen, def->dims[0] + 1);
    } else {
        gen_num(gen, node->kids[0], depth);
        emit(gen, "jsr rt_fp_to_int");
        gen_bounds(gen, def->dims[0] + 1);
        copy_mem(gen, "rt_ia", "rt_ai", 2);
        gen_num(gen, node->kids[1], depth);
        emit(gen, "jsr rt_fp_to_int");
        gen_bounds(gen, def->dims[1] + 1);
        copy_mem(gen, "rt_ia", "rt_ai2", 2);
        copy_mem(gen, "rt_ai", "rt_ia", 2);
        emit(gen, "lda #<%d", def->dims[1] + 1);
        emit(gen, "sta rt_ia2");
        emit(gen, "lda #>%d", def->dims[1] + 1);
        emit(gen, "sta rt_ia2+1");
        emit(gen, "jsr rt_mul16");
        emit(gen, "clc");
        emit(gen, "lda rt_ia");
        emit(gen, "adc rt_ai2");
        emit(gen, "sta rt_ia");
        emit(gen, "lda rt_ia+1");
        emit(gen, "adc rt_ai2+1");
        emit(gen, "sta rt_ia+1");
    }
    for (base = 0; base < (size == 2 ? 1 : 2); base++) {
        emit(gen, "asl rt_ia");
        emit(gen, "rol rt_ia+1");
    }
    emit(gen, "lda rt_ia");
    emit(gen, "clc");
    emit(gen, "adc #<a_%s", label_for(node->name));
    emit(gen, "sta rt_ptr");
    emit(gen, "lda rt_ia+1");
    emit(gen, "adc #>a_%s", label_for(node->name));
    emit(gen, "sta rt_ptr+1");
}

static int comparison_kind(const char *op)
{
    if (strcmp(op, "=") == 0) return 1;
    if (strcmp(op, "<>") == 0) return 1;
    if (strcmp(op, "<") == 0) return 0;
    if (strcmp(op, ">") == 0) return 2;
    if (strcmp(op, "<=") == 0) return 2;
    if (strcmp(op, ">=") == 0) return 0;
    return 0;
}

static int needs_inversion(const char *op)
{
    return strcmp(op, "<>") == 0 || strcmp(op, "<=") == 0 ||
           strcmp(op, ">=") == 0;
}

static void gen_comparison(Gen *gen, Node *node, int depth)
{
    int comparison;

    if (is_string_node(gen, node->x) || is_string_node(gen, node->y)) {
        char *temp = NULL;
        if (!(is_string_node(gen, node->x) && is_string_node(gen, node->y)))
            fail(node->line, "cannot compare a string with a number");
        gen_str(gen, node->x, depth);
        {
            char buffer[32];
            snprintf(buffer, sizeof(buffer), "rt_st%d", depth);
            temp = xstrdup(buffer);
        }
        copy_mem(gen, "rt_sa", temp, 2);
        gen_str(gen, node->y, depth + 1);
        copy_mem(gen, "rt_sa", "rt_sb", 2);
        copy_mem(gen, temp, "rt_sa", 2);
        emit(gen, "jsr rt_str_cmp");
        free(temp);
    } else {
        char buffer[32];
        snprintf(buffer, sizeof(buffer), "rt_t%d", depth);
        gen_num(gen, node->x, depth);
        copy_mem(gen, "rt_ra", buffer, 4);
        gen_num(gen, node->y, depth + 1);
        copy_mem(gen, "rt_ra", "rt_rb", 4);
        copy_mem(gen, buffer, "rt_ra", 4);
        emit(gen, "jsr rt_fp_cmp");
    }
    comparison = comparison_kind(node->name);
    if (needs_inversion(node->name)) {
        char *true_label = new_label(gen, "BT");
        char *done = new_label(gen, "BD");
        emit(gen, "cmp #%d", comparison);
        emit(gen, "bne %s", true_label);
        emit(gen, "lda #0");
        emit(gen, "jsr rt_set_bool");
        emit(gen, "jmp %s", done);
        label(gen, true_label);
        emit(gen, "lda #1");
        emit(gen, "jsr rt_set_bool");
        label(gen, done);
    } else {
        set_bool(gen, comparison);
    }
}

static void gen_binop(Gen *gen, Node *node, int depth)
{
    const char *op = node->name;
    char buffer[32];
    const char *routine = NULL;
    char *var = new_label(gen, "BV");

    (void)var;
    free(var);

    if (strcmp(op, "=") == 0 || strcmp(op, "<>") == 0 || strcmp(op, "<") == 0 ||
        strcmp(op, ">") == 0 || strcmp(op, "<=") == 0 ||
        strcmp(op, ">=") == 0) {
        gen_comparison(gen, node, depth);
        return;
    }
    if (strcmp(op, "AND") == 0 || strcmp(op, "OR") == 0) {
        snprintf(buffer, sizeof(buffer), "rt_t%d", depth);
        gen_num(gen, node->x, depth);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", buffer, 2);
        gen_num(gen, node->y, depth + 1);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ia2", 2);
        copy_mem(gen, buffer, "rt_ia", 2);
        emit(gen, "jsr rt_%s", strcmp(op, "AND") == 0 ? "and" : "or");
        emit(gen, "jsr rt_int_to_fp");
        return;
    }

    snprintf(buffer, sizeof(buffer), "rt_t%d", depth);
    gen_num(gen, node->x, depth);
    copy_mem(gen, "rt_ra", buffer, 4);
    if (strcmp(op, "^") == 0) {
        gen_num(gen, node->y, depth + 1);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, buffer, "rt_ra", 4);
        emit(gen, "jsr rt_fp_pow");
        return;
    }
    gen_num(gen, node->y, depth + 1);
    copy_mem(gen, "rt_ra", "rt_rb", 4);
    copy_mem(gen, buffer, "rt_ra", 4);
    if (strcmp(op, "+") == 0)
        routine = "rt_fp_add";
    else if (strcmp(op, "-") == 0)
        routine = "rt_fp_sub";
    else if (strcmp(op, "*") == 0)
        routine = "rt_fp_mul";
    else if (strcmp(op, "/") == 0)
        routine = "rt_fp_div";
    else if (strcmp(op, "MOD") == 0)
        routine = "rt_fp_mod";
    else
        fail(node->line, "unknown operator %s", op);
    emit(gen, "jsr %s", routine);
}

static void gen_num_func(Gen *gen, Node *node, int depth)
{
    const char *name = node->name;
    int nargs = node->nkids;

    if (strcmp(name, "ABS") == 0 || strcmp(name, "SGN") == 0 ||
        strcmp(name, "INT") == 0 || strcmp(name, "SQR") == 0 ||
        strcmp(name, "RND") == 0 || strcmp(name, "PEEK") == 0 ||
        strcmp(name, "DEEK") == 0 ||
        strcmp(name, "SIN") == 0 || strcmp(name, "COS") == 0 ||
        strcmp(name, "TAN") == 0 || strcmp(name, "ATN") == 0 ||
        strcmp(name, "EXP") == 0 || strcmp(name, "LOG") == 0) {
        const char *routine;
        if (strcmp(name, "RND") == 0) {
            if (nargs)
                gen_num(gen, node->kids[0], depth);
        } else {
            if (nargs != 1)
                fail(node->line, "%s() needs one argument", name);
            gen_num(gen, node->kids[0], depth);
        }
        if (strcmp(name, "ABS") == 0) routine = "rt_abs_ra";
        else if (strcmp(name, "SGN") == 0) routine = "rt_fp_sgn";
        else if (strcmp(name, "INT") == 0) routine = "rt_fp_int";
        else if (strcmp(name, "SQR") == 0) routine = "rt_fp_sqr";
        else if (strcmp(name, "RND") == 0) routine = "rt_rnd";
        else if (strcmp(name, "PEEK") == 0) routine = "rt_peek";
        else if (strcmp(name, "DEEK") == 0) routine = "rt_deek";
        else if (strcmp(name, "SIN") == 0) routine = "rt_fp_sin";
        else if (strcmp(name, "COS") == 0) routine = "rt_fp_cos";
        else if (strcmp(name, "TAN") == 0) routine = "rt_fp_tan";
        else if (strcmp(name, "ATN") == 0) routine = "rt_fp_atn";
        else if (strcmp(name, "EXP") == 0) routine = "rt_fp_exp";
        else routine = "rt_fp_log";
        if (strcmp(name, "PEEK") == 0 || strcmp(name, "DEEK") == 0)
            emit(gen, "jsr rt_fp_to_int");
        if (strcmp(name, "SIN") == 0 || strcmp(name, "COS") == 0 ||
            strcmp(name, "TAN") == 0 || strcmp(name, "ATN") == 0 ||
            strcmp(name, "EXP") == 0 || strcmp(name, "LOG") == 0)
            gen->uses_math = 1;
        emit(gen, "jsr %s", routine);
        return;
    }
    if (strcmp(name, "LEN") == 0 || strcmp(name, "ASC") == 0 ||
        strcmp(name, "VAL") == 0) {
        char buffer[64];
        if (nargs != 1 || !is_string_node(gen, node->kids[0]))
            fail(node->line, "%s$() needs a string argument", name);
        gen_str(gen, node->kids[0], depth);
        snprintf(buffer, sizeof(buffer), "rt_str_%s",
                 strcmp(name, "LEN") == 0 ? "len"
                 : strcmp(name, "ASC") == 0 ? "asc" : "val");
        emit(gen, "jsr %s", buffer);
        return;
    }
    if (strcmp(name, "PI") == 0) {
        load_fp(gen, 3.141592653589793);
        return;
    }
    if (strcmp(name, "TRUE") == 0) {
        load_fp(gen, 1);
        return;
    }
    if (strcmp(name, "FALSE") == 0) {
        load_fp(gen, 0);
        return;
    }
    if (strcmp(name, "FRE") == 0) {
        gen->uses_ext = 1;
        emit(gen, "jsr rt_fre");
        return;
    }
    if (strcmp(name, "POS") == 0) {
        gen->uses_ext = 1;
        emit(gen, "jsr rt_pos");
        return;
    }
    if (strcmp(name, "POINT") == 0) {
        if (nargs != 2)
            fail(node->line, "POINT() needs two arguments");
        gen_num(gen, node->kids[0], depth);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ai", 2);
        gen_num(gen, node->kids[1], depth + 1);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ia2", 2);
        copy_mem(gen, "rt_ai", "rt_ia", 2);
        gen->uses_ext = 1;
        emit(gen, "jsr rt_point");
        return;
    }
    fail(node->line, "%s() is not supported by this compiler", name);
}

static void gen_str(Gen *gen, Node *node, int depth)
{
    if (node->type == N_STR) {
        char *lab = literal(gen, node->str);
        emit(gen, "lda #<%s", lab);
        emit(gen, "sta rt_sa");
        emit(gen, "lda #>%s", lab);
        emit(gen, "sta rt_sa+1");
        return;
    }
    if (node->type == N_VAR) {
        if (!ends_with_dollar(node->name))
            fail(node->line, "numeric variable used as a string");
        copy_mem(gen, scalar(gen, node->name), "rt_sa", 2);
        return;
    }
    if (node->type == N_ARRAY) {
        if (!ends_with_dollar(node->name))
            fail(node->line, "numeric array used as a string");
        gen_array_address(gen, node, depth);
        emit(gen, "ldy #0");
        emit(gen, "lda (rt_ptr),y");
        emit(gen, "sta rt_sa");
        emit(gen, "iny");
        emit(gen, "lda (rt_ptr),y");
        emit(gen, "sta rt_sa+1");
        return;
    }
    if (node->type == N_BINOP && strcmp(node->name, "+") == 0) {
        char buffer[32];
        if (!(is_string_node(gen, node->x) && is_string_node(gen, node->y)))
            fail(node->line, "cannot mix strings and numbers with +");
        gen_str(gen, node->x, depth);
        snprintf(buffer, sizeof(buffer), "rt_st%d", depth);
        copy_mem(gen, "rt_sa", buffer, 2);
        gen_str(gen, node->y, depth + 1);
        copy_mem(gen, buffer, "rt_sb", 2);
        emit(gen, "jsr rt_concat");
        return;
    }
    if (node->type == N_FUNC) {
        const char *name = node->name;
        int nargs = node->nkids;
        if (strcmp(name, "CHR$") == 0) {
            if (nargs != 1)
                fail(node->line, "CHR$ needs one argument");
            gen_num(gen, node->kids[0], depth);
            emit(gen, "jsr rt_str_chr");
            return;
        }
        if (strcmp(name, "KEY$") == 0) {
            if (nargs)
                fail(node->line, "KEY$ takes no arguments");
            emit(gen, "jsr rt_key_str");
            return;
        }
        if (strcmp(name, "STR$") == 0) {
            if (nargs != 1)
                fail(node->line, "STR$ needs one argument");
            gen_num(gen, node->kids[0], depth);
            emit(gen, "jsr rt_str_str");
            return;
        }
        if (strcmp(name, "HEX$") == 0) {
            if (nargs != 1)
                fail(node->line, "HEX$ needs one argument");
            gen_num(gen, node->kids[0], depth);
            emit(gen, "jsr rt_str_hex");
            return;
        }
        if (strcmp(name, "LEFT$") == 0 || strcmp(name, "RIGHT$") == 0) {
            char buffer[32];
            if (nargs != 2)
                fail(node->line, "%s needs two arguments", name);
            if (!is_string_node(gen, node->kids[0]))
                fail(node->line, "%s needs a string first argument", name);
            gen_str(gen, node->kids[0], depth);
            snprintf(buffer, sizeof(buffer), "rt_st%d", depth);
            copy_mem(gen, "rt_sa", buffer, 2);
            gen_num(gen, node->kids[1], depth + 1);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, buffer, "rt_sa", 2);
            emit(gen, "jsr rt_str_%s",
                 strcmp(name, "LEFT$") == 0 ? "left" : "right");
            return;
        }
        if (strcmp(name, "MID$") == 0) {
            char buffer[32];
            if (nargs != 2 && nargs != 3)
                fail(node->line, "MID$ needs two or three arguments");
            if (!is_string_node(gen, node->kids[0]))
                fail(node->line, "MID$ needs a string first argument");
            gen_str(gen, node->kids[0], depth);
            snprintf(buffer, sizeof(buffer), "rt_st%d", depth);
            copy_mem(gen, "rt_sa", buffer, 2);
            gen_num(gen, node->kids[1], depth + 1);
            emit(gen, "jsr rt_fp_to_int");
            {
                char tmp[32];
                snprintf(tmp, sizeof(tmp), "rt_t%d", depth);
                copy_mem(gen, "rt_ia", tmp, 2);
                if (nargs == 3) {
                    gen_num(gen, node->kids[2], depth + 2);
                    emit(gen, "jsr rt_fp_to_int");
                } else {
                    emit(gen, "lda #$FF");
                    emit(gen, "sta rt_ia");
                    emit(gen, "sta rt_ia+1");
                }
                copy_mem(gen, "rt_ia", "rt_ia2", 2);
                copy_mem(gen, tmp, "rt_ia", 2);
            }
            copy_mem(gen, buffer, "rt_sa", 2);
            emit(gen, "jsr rt_str_mid");
            return;
        }
        if (strcmp(name, "SCRN$") == 0) {
            if (nargs != 2)
                fail(node->line, "SCRN$ needs two arguments");
            gen_num(gen, node->kids[0], depth);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, "rt_ia", "rt_ai", 2);
            gen_num(gen, node->kids[1], depth + 1);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, "rt_ia", "rt_ia2", 2);
            copy_mem(gen, "rt_ai", "rt_ia", 2);
            gen->uses_ext = 1;
            emit(gen, "jsr rt_str_scrn");
            return;
        }
        fail(node->line, "%s is not a string function", name);
    }
    fail(node->line, "expected a string expression");
}

static void gen_num(Gen *gen, Node *node, int depth)
{
    if (depth > 7)
        fail(node->line, "expression nested too deeply");
    if (depth > gen->depth)
        gen->depth = depth;

    switch (node->type) {
    case N_NUM:
        load_fp(gen, node->num);
        return;
    case N_VAR: {
        const char *label;
        if (ends_with_dollar(node->name))
            fail(node->line, "string variable used as a number");
        label = param_lookup(gen, node->name);
        if (!label)
            label = scalar(gen, node->name);
        copy_mem(gen, label, "rt_ra", 4);
        return;
    }
    case N_ARRAY: {
        char *loop;
        if (ends_with_dollar(node->name))
            fail(node->line, "string array used as a number");
        gen_array_address(gen, node, depth);
        loop = new_label(gen, "al");
        emit(gen, "ldy #3");
        label(gen, loop);
        emit(gen, "lda (rt_ptr),y");
        emit(gen, "sta rt_ra,y");
        emit(gen, "dey");
        emit(gen, "bpl %s", loop);
        free(loop);
        return;
    }
    case N_UNOP:
        if (strcmp(node->name, "-") == 0) {
            gen_num(gen, node->x, depth);
            emit(gen, "jsr rt_neg_ra");
        } else if (strcmp(node->name, "+") == 0) {
            gen_num(gen, node->x, depth);
        } else {
            gen_num(gen, node->x, depth);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "jsr rt_not");
            emit(gen, "jsr rt_int_to_fp");
        }
        return;
    case N_FNCALL: {
        FnDef *fn = find_function(gen, node->name);
        int i;
        if (!fn)
            fail(node->line, "DEF FN %s was not defined", node->name);
        if (node->nkids != fn->def->nkids)
            fail(node->line, "FN %s takes %d arguments", node->name,
                 fn->def->nkids);
        for (i = 0; i < node->nkids; i++) {
            char *lab = param_label(fn->def->name,
                                    fn->def->kids[i]->name);
            gen_num(gen, node->kids[i], depth);
            copy_mem(gen, "rt_ra", lab, 4);
            free(lab);
        }
        emit(gen, "jsr FN_%s", label_for(fn->def->name));
        return;
    }
    case N_BINOP:
        gen_binop(gen, node, depth);
        return;
    case N_FUNC:
        gen_num_func(gen, node, depth);
        return;
    default:
        fail(node->line, "unsupported numeric expression");
    }
}

/* -- statements --------------------------------------------------------- */
static void store_scalar(Gen *gen, const char *name, int count)
{
    const char *label = scalar(gen, name);
    const char *source = ends_with_dollar(name) ? "rt_sa" : "rt_ra";
    copy_mem(gen, source, label, count);
}

static void store_pointer(Gen *gen, int count)
{
    int i;
    if (count == 4) {
        char *loop = new_label(gen, "sp");
        emit(gen, "ldy #3");
        label(gen, loop);
        emit(gen, "lda rt_ra,y");
        emit(gen, "sta (rt_ptr),y");
        emit(gen, "dey");
        emit(gen, "bpl %s", loop);
        free(loop);
        return;
    }
    for (i = 0; i < count; i++) {
        emit(gen, "ldy #%d", i);
        emit(gen, "lda %s+%d", count == 2 ? "rt_sa" : "rt_ra", i);
        emit(gen, "sta (rt_ptr),y");
    }
}

static void statement(Gen *gen, Node *node);

static void do_assign(Gen *gen, Node *node)
{
    Node *target = node->x;
    Node *expr = node->y;

    if (target->type == N_VAR) {
        if (ends_with_dollar(target->name)) {
            if (!is_string_node(gen, expr))
                fail(node->line, "cannot assign a number to %s", target->name);
            gen_str(gen, expr, 0);
            store_scalar(gen, target->name, 2);
        } else {
            if (is_string_node(gen, expr))
                fail(node->line, "cannot assign a string to %s", target->name);
            gen_num(gen, expr, 0);
            store_scalar(gen, target->name, 4);
        }
        return;
    }
    if (ends_with_dollar(target->name)) {
        if (!is_string_node(gen, expr))
            fail(node->line, "cannot assign a number to %s", target->name);
        gen_str(gen, expr, 0);
        copy_mem(gen, "rt_sa", "rt_scratch2", 2);
        gen_array_address(gen, target, 0);
        copy_mem(gen, "rt_scratch2", "rt_sa", 2);
        store_pointer(gen, 2);
    } else {
        if (is_string_node(gen, expr))
            fail(node->line, "cannot assign a string to %s", target->name);
        gen_num(gen, expr, 0);
        copy_mem(gen, "rt_ra", "rt_scratch", 4);
        gen_array_address(gen, target, 0);
        copy_mem(gen, "rt_scratch", "rt_ra", 4);
        store_pointer(gen, 4);
    }
}

static void do_print(Gen *gen, Node *node)
{
    int i;
    char last_sep = 0;

    if (!node->nkids) {
        emit(gen, "jsr rt_newline");
        return;
    }
    for (i = 0; i < node->nkids; i++) {
        Node *expr = node->kids[i];
        last_sep = node->seps[i];
        if (expr->type == N_FUNC && strcmp(expr->name, "TAB") == 0) {
            if (expr->nkids != 1)
                fail(node->line, "TAB needs one argument");
            gen_num(gen, expr->kids[0], 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "jsr rt_print_tab");
        } else if (expr->type == N_FUNC && strcmp(expr->name, "SPC") == 0) {
            if (expr->nkids != 1)
                fail(node->line, "SPC needs one argument");
            gen_num(gen, expr->kids[0], 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "jsr rt_print_spaces");
        } else if (is_string_node(gen, expr)) {
            gen_str(gen, expr, 0);
            emit(gen, "jsr rt_print_str");
        } else {
            gen_num(gen, expr, 0);
            emit(gen, "jsr rt_print_num");
        }
        if (node->seps[i] == ',')
            emit(gen, "jsr rt_print_comma");
    }
    if (!last_sep)
        emit(gen, "jsr rt_newline");
}

static void do_if(Gen *gen, Node *node)
{
    char *else_label = new_label(gen, "IE");
    char *end_label = new_label(gen, "IX");
    int i;

    gen_num(gen, node->x, 0);
    emit(gen, "jsr rt_truthy");
    emit(gen, "cmp #0");
    emit(gen, "beq %s", node->nkids2 ? else_label : end_label);
    for (i = 0; i < node->nkids; i++)
        statement(gen, node->kids[i]);
    if (node->nkids2) {
        emit(gen, "jmp %s", end_label);
        label(gen, else_label);
        for (i = 0; i < node->nkids2; i++)
            statement(gen, node->kids2[i]);
    }
    label(gen, end_label);
}

static void add_jump(Gen *gen, int target, int line)
{
    if (gen->njumps == gen->capjumps) {
        gen->capjumps = gen->capjumps ? gen->capjumps * 2 : 32;
        gen->jumps = xrealloc(gen->jumps,
                              sizeof(Jump) * (size_t)gen->capjumps);
    }
    gen->jumps[gen->njumps].target = target;
    gen->jumps[gen->njumps].line = line;
    gen->njumps++;
}

static void push_for(Gen *gen, const char *done, const char *var)
{
    if (gen->nfor >= 32)
        fail(-1, "FOR loops nested too deeply");
    gen->for_stack[gen->nfor].done = xstrdup(done);
    gen->for_stack[gen->nfor].var = xstrdup(var);
    gen->nfor++;
}

static void do_for(Gen *gen, Node *node)
{
    char *body = new_label(gen, "FB");
    char *done = new_label(gen, "FE");
    const char *var = scalar(gen, node->name);

    gen_num(gen, node->x, 0);
    store_scalar(gen, node->name, 4);
    gen_num(gen, node->y, 0);
    copy_mem(gen, "rt_ra", "rt_rb", 4);
    if (node->z)
        gen_num(gen, node->z, 0);
    else
        load_fp(gen, 1.0);
    emit(gen, "lda #<%s", var);
    emit(gen, "sta rt_for_var");
    emit(gen, "lda #>%s", var);
    emit(gen, "sta rt_for_var+1");
    emit(gen, "lda #<%s", body);
    emit(gen, "sta rt_for_body");
    emit(gen, "lda #>%s", body);
    emit(gen, "sta rt_for_body+1");
    emit(gen, "jsr rt_for_push");
    emit(gen, "jsr rt_for_test");
    emit(gen, "cmp #1");
    emit(gen, "beq %s", done);
    label(gen, body);
    push_for(gen, done, node->name);
}

static void do_next(Gen *gen, Node *node)
{
    int i, count;

    if (!gen->nfor)
        fail(node->line, "NEXT without FOR");
    count = node->nkids ? node->nkids : 1;
    for (i = 0; i < count; i++) {
        const char *name = node->nkids ? node->kids[i]->name
                                       : gen->for_stack[gen->nfor - 1].var;
        char *done;
        const char *var;
        if (!gen->nfor)
            fail(node->line, "too many variables in NEXT");
        gen->nfor--;
        done = gen->for_stack[gen->nfor].done;
        var = gen->for_stack[gen->nfor].var;
        if (strcasecmp(name, var) != 0)
            fail(node->line, "NEXT %s does not match FOR %s", name, var);
        emit(gen, "jsr rt_for_next");
        label(gen, done);
    }
}

static void do_on(Gen *gen, Node *node)
{
    char *out = new_label(gen, "ONX");
    char **labels;
    int i, count = node->nnums;

    gen_num(gen, node->x, 0);
    emit(gen, "jsr rt_fp_to_int");
    labels = xmalloc(sizeof(char *) * (size_t)count);
    for (i = 0; i < count; i++) {
        char prefix[16];
        snprintf(prefix, sizeof(prefix), "ON%d", i);
        labels[i] = new_label(gen, prefix);
    }
    emit(gen, "lda rt_ia+1");
    emit(gen, "bne %s", out);
    emit(gen, "lda rt_ia");
    emit(gen, "beq %s", out);
    for (i = 0; i < count; i++) {
        emit(gen, "cmp #%d", i + 1);
        emit(gen, "beq %s", labels[i]);
    }
    emit(gen, "jmp %s", out);
    for (i = 0; i < count; i++) {
        int target = node->nums[i];
        add_jump(gen, target, node->line);
        label(gen, labels[i]);
        if (strcmp(node->name, "GOSUB") == 0) {
            char *ret = new_label(gen, "GR");
            emit(gen, "lda #<%s", ret);
            emit(gen, "ldx #>%s", ret);
            emit(gen, "jsr rt_gosub_push");
            emit(gen, "jmp L_%d", target);
            label(gen, ret);
            emit(gen, "jmp %s", out);
        } else {
            emit(gen, "jmp L_%d", target);
        }
    }
    label(gen, out);
    free(labels);
}

static void do_dim(Gen *gen, Node *node)
{
    int i, j;
    for (i = 0; i < node->nkids; i++) {
        Node *decl = node->kids[i];
        ArrayDef *def;
        int dims[2];
        int ndims = decl->nkids;
        for (j = 0; j < gen->narrays; j++)
            if (strcmp(gen->arrays[j].name, decl->name) == 0)
                fail(node->line, "array %s already dimensioned", decl->name);
        if (ndims > 2)
            fail(node->line,
                 "only one and two dimensional arrays are supported");
        for (j = 0; j < ndims; j++) {
            if (decl->kids[j]->type != N_NUM)
                fail(node->line, "DIM needs constant dimensions");
            dims[j] = (int)decl->kids[j]->num;
            if (dims[j] < 0 || dims[j] > 255)
                fail(node->line, "array dimension out of range");
        }
        def = array_def(gen, decl->name);
        def->ndims = ndims;
        for (j = 0; j < ndims; j++)
            def->dims[j] = dims[j];
    }
}

static void do_data(Gen *gen, Node *node)
{
    int i;
    for (i = 0; i < node->nkids; i++) {
        Node *item = node->kids[i];
        if (gen->ndata == gen->capdata) {
            gen->capdata = gen->capdata ? gen->capdata * 2 : 32;
            gen->data = xrealloc(gen->data,
                                 sizeof(DataItem) * (size_t)gen->capdata);
        }
        gen->data[gen->ndata].line = node->line;
        if (item->flag == 0) {
            gen->data[gen->ndata].kind = 0;
            gen->data[gen->ndata].value = (int)fixed(item->num);
            gen->data[gen->ndata].label = NULL;
        } else {
            gen->data[gen->ndata].kind = 1;
            gen->data[gen->ndata].value = 0;
            gen->data[gen->ndata].label = literal(gen, item->str);
        }
        gen->ndata++;
    }
    if (node->nkids) {
        if (!gen->ndata_lines ||
            gen->data_lines[gen->ndata_lines - 1].line != node->line) {
            char buffer[32];
            if (gen->ndata_lines == gen->capdata_lines) {
                gen->capdata_lines = gen->capdata_lines ?
                    gen->capdata_lines * 2 : 16;
                gen->data_lines = xrealloc(gen->data_lines,
                                           sizeof(DataLine) *
                                           (size_t)gen->capdata_lines);
            }
            snprintf(buffer, sizeof(buffer), "D_%d", node->line);
            gen->data_lines[gen->ndata_lines].line = node->line;
            gen->data_lines[gen->ndata_lines].label = xstrdup(buffer);
            gen->ndata_lines++;
        }
    }
}

static void do_read(Gen *gen, Node *node)
{
    int i;
    for (i = 0; i < node->nkids; i++) {
        Node *target = node->kids[i];
        int is_str = ends_with_dollar(target->name);
        if (is_str) {
            emit(gen, "jsr rt_read_str");
            copy_mem(gen, "rt_sa", "rt_scratch2", 2);
        } else {
            emit(gen, "jsr rt_read_num");
            copy_mem(gen, "rt_ra", "rt_scratch", 4);
        }
        if (target->type == N_VAR) {
            if (is_str) {
                copy_mem(gen, "rt_scratch2", "rt_sa", 2);
                store_scalar(gen, target->name, 2);
            } else {
                copy_mem(gen, "rt_scratch", "rt_ra", 4);
                store_scalar(gen, target->name, 4);
            }
        } else {
            gen_array_address(gen, target, 0);
            if (is_str) {
                copy_mem(gen, "rt_scratch2", "rt_sa", 2);
                store_pointer(gen, 2);
            } else {
                copy_mem(gen, "rt_scratch", "rt_ra", 4);
                store_pointer(gen, 4);
            }
        }
    }
}

static void do_play(Gen *gen, Node *node)
{
    const char *music;
    int index = 0, octave = 4, length = 4;
    char upper[512];
    static const int semitones[7] = { 0, 2, 4, 5, 7, 9, 11 };
    static const char notenames[7] = { 'C', 'D', 'E', 'F', 'G', 'A', 'B' };
    static const int lengths[9] = { 0, 16, 8, 6, 4, 3, 2, 2, 1 };
    size_t i;

    if (node->x->type != N_STR)
        fail(node->line,
             "PLAY needs a string literal in this compiler");
    music = node->x->str;
    if (strlen(music) >= sizeof(upper))
        fail(node->line, "PLAY string too long");
    for (i = 0; i < strlen(music); i++)
        upper[i] = (char)toupper((unsigned char)music[i]);
    upper[strlen(music)] = 0;

    while (upper[index]) {
        char ch = upper[index];
        int semitone;
        int ticks;
        int period = -1;
        if (ch == ' ') {
            index++;
            continue;
        }
        if (ch == 'O') {
            index++;
            if (!isdigit((unsigned char)upper[index]))
                fail(node->line, "PLAY needs an octave digit after O");
            octave = upper[index] - '0';
            if (octave < 1 || octave > 6)
                fail(node->line, "PLAY octave must be 1 to 6");
            index++;
            continue;
        }
        if (ch != 'R' && !strchr("CDEFGAB", ch))
            fail(node->line,
                 "PLAY only understands notes A-G, R, O<octave> and lengths 1-8");
        semitone = 0;
        if (ch != 'R') {
            int k;
            for (k = 0; k < 7; k++)
                if (notenames[k] == ch)
                    semitone = semitones[k];
        }
        index++;
        if (upper[index] == '#' || upper[index] == '+' || upper[index] == '-') {
            if (ch == 'R')
                fail(node->line, "PLAY cannot sharpen a rest");
            semitone += (upper[index] == '-') ? -1 : 1;
            index++;
        }
        if (isdigit((unsigned char)upper[index])) {
            length = upper[index] - '0';
            if (length < 1 || length > 8)
                fail(node->line, "PLAY lengths run from 1 to 8");
            index++;
        }
        ticks = lengths[length];
        if (ch != 'R') {
            double frequency = 440.0 * pow(2.0, (octave - 4) +
                                           (semitone - 9) / 12.0);
            period = (int)python_round(62500.0 / frequency);
            if (period < 1) period = 1;
            if (period > 4095) period = 4095;
        }
        emit(gen, "lda #%d", period < 0 ? 3 : 0);
        emit(gen, "sta rt_snd_ch");
        emit(gen, "lda #0");
        emit(gen, "sta rt_snd_ch+1");
        if (period >= 0) {
            emit(gen, "lda #%d", period & 0xFF);
            emit(gen, "sta rt_snd_per");
            emit(gen, "lda #%d", (period >> 8) & 0xFF);
            emit(gen, "sta rt_snd_per+1");
        }
        emit(gen, "lda #%d", ticks);
        emit(gen, "sta rt_snd_dur");
        emit(gen, "lda #0");
        emit(gen, "sta rt_snd_dur+1");
        emit(gen, "jsr rt_sound");
    }
}

static void gen_plot_args(Gen *gen, Node *x, Node *y)
{
    gen_num(gen, x, 0);
    emit(gen, "jsr rt_fp_to_int");
    copy_mem(gen, "rt_ia", "rt_ai", 2);
    gen_num(gen, y, 0);
    emit(gen, "jsr rt_fp_to_int");
    copy_mem(gen, "rt_ia", "rt_ia2", 2);
    copy_mem(gen, "rt_ai", "rt_ia", 2);
}

static void do_def(Gen *gen, Node *node)
{
    int i, j;
    if (find_function(gen, node->name))
        fail(node->line, "DEF FN %s defined twice", node->name);
    for (i = 0; i < node->nkids; i++) {
        for (j = 0; j < i; j++)
            if (strcasecmp(node->kids[i]->name, node->kids[j]->name) == 0)
                fail(node->line, "duplicate parameter %s", node->kids[i]->name);
        {
            char *lab = param_label(node->name, node->kids[i]->name);
            int seen = 0, k;
            for (k = 0; k < gen->nparam_vars; k++)
                if (strcmp(gen->param_vars[k], lab) == 0)
                    seen = 1;
            if (!seen) {
                if (gen->nparam_vars == gen->capparam_vars) {
                    gen->capparam_vars = gen->capparam_vars ?
                        gen->capparam_vars * 2 : 8;
                    gen->param_vars = xrealloc(gen->param_vars,
                                               sizeof(char *) *
                                               (size_t)gen->capparam_vars);
                }
                gen->param_vars[gen->nparam_vars++] = lab;
            } else {
                free(lab);
            }
        }
    }
    if (gen->nfunctions == gen->capfunctions) {
        gen->capfunctions = gen->capfunctions ? gen->capfunctions * 2 : 8;
        gen->functions = xrealloc(gen->functions,
                                  sizeof(FnDef) * (size_t)gen->capfunctions);
    }
    gen->functions[gen->nfunctions].name = xstrdup(node->name);
    gen->functions[gen->nfunctions].def = node;
    gen->nfunctions++;
}

static const char *first_line_label(Gen *gen)
{
    static char buffer[32];
    snprintf(buffer, sizeof(buffer), "L_%d", gen->program->lines[0].number);
    return buffer;
}

static void statement(Gen *gen, Node *node)
{
    switch (node->type) {
    case S_NOP:
        return;
    case S_ASSIGN:
        do_assign(gen, node);
        return;
    case S_PRINT:
        do_print(gen, node);
        return;
    case S_IF:
        do_if(gen, node);
        return;
    case S_GOTO:
        add_jump(gen, node->nums[0], node->line);
        emit(gen, "jmp L_%d", node->nums[0]);
        return;
    case S_GOSUB: {
        char *ret = new_label(gen, "GR");
        add_jump(gen, node->nums[0], node->line);
        emit(gen, "lda #<%s", ret);
        emit(gen, "ldx #>%s", ret);
        emit(gen, "jsr rt_gosub_push");
        emit(gen, "jmp L_%d", node->nums[0]);
        label(gen, ret);
        return;
    }
    case S_RETURN:
        emit(gen, "jmp rt_return");
        return;
    case S_ON:
        do_on(gen, node);
        return;
    case S_FOR:
        do_for(gen, node);
        return;
    case S_NEXT:
        do_next(gen, node);
        return;
    case S_REPEAT: {
        char *top;
        if (gen->nrepeat >= 32)
            fail(node->line, "REPEAT loops nested too deeply");
        top = new_label(gen, "RP");
        label(gen, top);
        gen->repeat_stack[gen->nrepeat] = top;
        gen->repeat_lines[gen->nrepeat] = node->line;
        gen->nrepeat++;
        return;
    }
    case S_UNTIL:
        if (!gen->nrepeat)
            fail(node->line, "UNTIL without REPEAT");
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_truthy");
        emit(gen, "cmp #0");
        /* Loop back while the condition is false. */
        emit(gen, "beq %s", gen->repeat_stack[--gen->nrepeat]);
        return;
    case S_DIM:
        do_dim(gen, node);
        return;
    case S_DATA:
        do_data(gen, node);
        return;
    case S_READ:
        do_read(gen, node);
        return;
    case S_RESTORE:
        if (!node->x) {
            emit(gen, "lda #<data_table");
            emit(gen, "sta rt_data_ptr");
            emit(gen, "lda #>data_table");
            emit(gen, "sta rt_data_ptr+1");
        } else {
            load_fp(gen, node->x->num);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "jsr rt_restore_line");
        }
        return;
    case S_END:
        emit(gen, "jmp rt_halt");
        return;
    case S_CLS:
    case S_TEXT:
        emit(gen, "jsr rt_cls");
        return;
    case S_INPUT: {
        int i;
        if (node->str) {
            Node lit;
            memset(&lit, 0, sizeof(lit));
            lit.type = N_STR;
            lit.str = node->str;
            lit.line = node->line;
            gen_str(gen, &lit, 0);
            emit(gen, "jsr rt_input_prompt");
        } else {
            emit(gen, "jsr rt_input_question");
        }
        for (i = 0; i < node->nkids; i++) {
            Node *target = node->kids[i];
            if (i)
                emit(gen, "jsr rt_input_question");
            if (ends_with_dollar(target->name)) {
                emit(gen, "jsr rt_input_str");
                store_scalar(gen, target->name, 2);
            } else {
                emit(gen, "jsr rt_input_num");
                store_scalar(gen, target->name, 4);
            }
        }
        return;
    }
    case S_GET:
        emit(gen, "jsr rt_get_char");
        store_scalar(gen, node->x->name, 2);
        return;
    case S_HIRES:
        emit(gen, "jsr rt_hires");
        return;
    case S_SOUND:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_snd_ch", 2);
        gen_num(gen, node->y, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_snd_per", 2);
        gen_num(gen, node->z, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_snd_dur", 2);
        emit(gen, "jsr rt_sound");
        return;
    case S_PLAY:
        do_play(gen, node);
        return;
    /* The four predefined effects are the ROM's own routines: they program
       the AY registers and return, so no interrupts are needed.  The runtime
       wrapper calls the ROM entry, then waits out the decay and mutes the
       channels, so PING:SHOOT plays both sounds instead of cutting the first
       one off.  $FA86 (shared by all four) only borrows $14/$15. */
    case S_ZAP:
        emit(gen, "jsr rt_fx_zap");
        return;
    case S_PING:
        emit(gen, "jsr rt_fx_ping");
        return;
    case S_SHOOT:
        emit(gen, "jsr rt_fx_shoot");
        return;
    case S_EXPLODE:
        emit(gen, "jsr rt_fx_explode");
        return;
    case S_PLOT:
        gen_plot_args(gen, node->x, node->y);
        emit(gen, "jsr rt_plot");
        return;
    case S_DRAW:
        gen_plot_args(gen, node->x, node->y);
        emit(gen, "jsr rt_draw");
        return;
    case S_CIRCLE:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_circle");
        return;
    case S_CURMOV:
        gen_plot_args(gen, node->x, node->y);
        emit(gen, "jsr rt_curmov");
        return;
    case S_CURSET: {
        /* CURSET x,y[,m]: place the graphics cursor, and plot the pixel too
           when m is non-zero (the interpreter's default). */
        gen_plot_args(gen, node->x, node->y);
        emit(gen, "jsr rt_curmov");
        if (node->z) {
            char *skip = new_label(gen, "CS");
            gen_num(gen, node->z, 0);
            emit(gen, "jsr rt_truthy");
            emit(gen, "cmp #0");
            emit(gen, "beq %s", skip);
            emit(gen, "jsr rt_set_pixel");
            label(gen, skip);
        } else {
            emit(gen, "jsr rt_set_pixel");
        }
        return;
    }
    case S_PATTERN:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_pattern");
        return;
    case S_LORES:
        if (node->x) {
            gen_num(gen, node->x, 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "lda rt_ia");
        } else {
            emit(gen, "lda #2");
        }
        emit(gen, "jsr rt_lores");
        return;
    case S_INVERSE:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_inverse");
        return;
    case S_CHAR:
        if (node->z) {
            /* CHAR x,y,code: place the character, leaving the cursor after it. */
            gen_num(gen, node->z, 0);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, "rt_ia", "rt_scratch", 2);
            gen_num(gen, node->x, 0);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, "rt_ia", "rt_ai", 2);
            gen_num(gen, node->y, 0);
            emit(gen, "jsr rt_fp_to_int");
            copy_mem(gen, "rt_ia", "rt_ia2", 2);
            copy_mem(gen, "rt_ai", "rt_ia", 2);
            emit(gen, "jsr rt_char_pos");
        } else {
            gen_num(gen, node->x, 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "lda rt_ia");
            emit(gen, "jsr rt_putc");
        }
        return;
    case S_POKE:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ai", 2);
        gen_num(gen, node->y, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ia2", 2);
        copy_mem(gen, "rt_ai", "rt_ia", 2);
        emit(gen, "jsr rt_poke");
        return;
    case S_DOKE:
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ai", 2);
        gen_num(gen, node->y, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ia2", 2);
        copy_mem(gen, "rt_ai", "rt_ia", 2);
        emit(gen, "jsr rt_doke");
        return;
    case S_DEF:
        do_def(gen, node);
        return;
    case S_INK:
        gen->uses_ext = 1;
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_set_ink");
        return;
    case S_PAPER:
        gen->uses_ext = 1;
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_set_paper");
        return;
    case S_FILL:
        gen->uses_ext = 1;
        if (node->x) {
            gen_num(gen, node->x, 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "jsr rt_pattern");
        }
        emit(gen, "jsr rt_fill");
        return;
    case S_CALL:
        gen->uses_ext = 1;
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        emit(gen, "jsr rt_call");
        return;
    case S_WAIT:
        gen->uses_ext = 1;
        gen_num(gen, node->x, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ai", 2);
        gen_num(gen, node->y, 0);
        emit(gen, "jsr rt_fp_to_int");
        copy_mem(gen, "rt_ia", "rt_ia2", 2);
        if (node->z) {
            gen_num(gen, node->z, 0);
            emit(gen, "jsr rt_fp_to_int");
            emit(gen, "lda rt_ia");
            emit(gen, "sta rt_waitx");
        } else {
            emit(gen, "lda #0");
            emit(gen, "sta rt_waitx");
        }
        copy_mem(gen, "rt_ai", "rt_ia", 2);
        emit(gen, "jsr rt_wait");
        return;
    case S_RUN:
        emit(gen, "jsr rt_init");
        emit(gen, "jmp %s", first_line_label(gen));
        return;
    case S_NEW:
        emit(gen, "jsr rt_init");
        emit(gen, "jmp rt_halt");
        return;
    case S_LIST:
    case S_CONT:
        return;
    default:
        fail(node->line, "cannot compile statement");
    }
}

/* -- output ------------------------------------------------------------- */
static int cmp_scalar(const void *a, const void *b)
{
    return strcmp(((const Scalar *)a)->name, ((const Scalar *)b)->name);
}

static int cmp_array(const void *a, const void *b)
{
    return strcmp(((const ArrayDef *)a)->name, ((const ArrayDef *)b)->name);
}

static int cmp_literal(const void *a, const void *b)
{
    return strcmp(((const Literal *)a)->label, ((const Literal *)b)->label);
}

static int has_data_line(Gen *gen, int line)
{
    int i;
    for (i = 0; i < gen->ndata_lines; i++)
        if (gen->data_lines[i].line == line)
            return 1;
    return 0;
}

static void gen_functions(Gen *gen)
{
    int i;
    for (i = 0; i < gen->nfunctions; i++) {
        FnDef *fn = &gen->functions[i];
        int saved_map = gen->nparam_map;
        int saved_for = gen->nfor;
        char buffer[256];
        int j;

        snprintf(buffer, sizeof(buffer), "FN_%s", label_for(fn->name));
        label(gen, buffer);
        gen->nparam_map = 0;
        for (j = 0; j < fn->def->nkids; j++) {
            char *upper = xstrdup(fn->def->kids[j]->name);
            char *pos;
            for (pos = upper; *pos; pos++)
                *pos = (char)toupper((unsigned char)*pos);
            gen->param_map[gen->nparam_map].name = upper;
            gen->param_map[gen->nparam_map].label =
                param_label(fn->name, fn->def->kids[j]->name);
            gen->nparam_map++;
        }
        gen->nfor = 0;
        gen_num(gen, fn->def->x, 0);
        gen->nparam_map = saved_map;
        gen->nfor = saved_for;
        emit(gen, "rts");
    }
}

static void emit_generated_data(Gen *gen)
{
    int i, j;

    raw(gen, "");
    raw(gen, "; ---- generated data ----");
    if (gen->nscalars) {
        Scalar *sorted = xmalloc(sizeof(Scalar) * (size_t)gen->nscalars);
        memcpy(sorted, gen->scalars, sizeof(Scalar) * (size_t)gen->nscalars);
        qsort(sorted, (size_t)gen->nscalars, sizeof(Scalar), cmp_scalar);
        for (i = 0; i < gen->nscalars; i++) {
            char buffer[256];
            snprintf(buffer, sizeof(buffer), "%s  .res %d", sorted[i].label,
                     ends_with_dollar(sorted[i].name) ? 2 : 4);
            raw(gen, buffer);
        }
        free(sorted);
    }
    if (gen->narrays) {
        ArrayDef *sorted = xmalloc(sizeof(ArrayDef) * (size_t)gen->narrays);
        memcpy(sorted, gen->arrays, sizeof(ArrayDef) * (size_t)gen->narrays);
        qsort(sorted, (size_t)gen->narrays, sizeof(ArrayDef), cmp_array);
        for (i = 0; i < gen->narrays; i++) {
            char buffer[256];
            int count = 1;
            int size = ends_with_dollar(sorted[i].name) ? 2 : 4;
            for (j = 0; j < sorted[i].ndims; j++)
                count *= sorted[i].dims[j] + 1;
            snprintf(buffer, sizeof(buffer), "a_%s  .res %d",
                     label_for(sorted[i].name), count * size);
            raw(gen, buffer);
        }
        free(sorted);
    }
    for (i = 0; i < gen->nparam_vars; i++) {
        char buffer[256];
        snprintf(buffer, sizeof(buffer), "%s  .res 4", gen->param_vars[i]);
        raw(gen, buffer);
    }
    if (gen->nliterals) {
        Literal *sorted = xmalloc(sizeof(Literal) * (size_t)gen->nliterals);
        memcpy(sorted, gen->literals, sizeof(Literal) * (size_t)gen->nliterals);
        qsort(sorted, (size_t)gen->nliterals, sizeof(Literal), cmp_literal);
        for (i = 0; i < gen->nliterals; i++) {
            size_t len = strlen(sorted[i].text);
            int start;
            label(gen, sorted[i].label);
            for (start = 0; start <= (int)len; start += 16) {
                Buf line;
                int k;
                buf_init(&line);
                buf_add(&line, "        .byte ");
                for (k = start; k < start + 16 && k <= (int)len; k++) {
                    unsigned char byte = k < (int)len ?
                        (unsigned char)sorted[i].text[k] : 0;
                    char piece[8];
                    snprintf(piece, sizeof(piece), "%s$%02X",
                             k == start ? "" : ",", byte);
                    buf_add(&line, piece);
                }
                raw(gen, line.data);
                buf_free(&line);
                if (start + 16 > (int)len)
                    break;
            }
        }
        free(sorted);
    } else {
        raw(gen, "rt_dummy_literal:");
        raw(gen, "        .byte 0");
    }

    raw(gen, "data_table:");
    {
        int current_line = -1;
        for (i = 0; i < gen->ndata; i++) {
            DataItem *item = &gen->data[i];
            char buffer[256];
            if (item->line != current_line && has_data_line(gen, item->line)) {
                snprintf(buffer, sizeof(buffer), "D_%d:", item->line);
                raw(gen, buffer);
                current_line = item->line;
            }
            if (item->kind == 0) {
                raw(gen, "        .byte 0");
                snprintf(buffer, sizeof(buffer),
                         "        .byte $%02X,$%02X,$%02X,$%02X",
                         item->value & 0xFF, (item->value >> 8) & 0xFF,
                         (item->value >> 16) & 0xFF,
                         (item->value >> 24) & 0xFF);
                raw(gen, buffer);
            } else {
                raw(gen, "        .byte 1");
                snprintf(buffer, sizeof(buffer), "        .word %s",
                         item->label);
                raw(gen, buffer);
            }
        }
    }
    raw(gen, "        .byte 2");
    raw(gen, "rt_data_lines:");
    for (i = 0; i < gen->ndata_lines; i++) {
        char buffer[128];
        snprintf(buffer, sizeof(buffer), "        .word %d,%s",
                 gen->data_lines[i].line, gen->data_lines[i].label);
        raw(gen, buffer);
    }
    raw(gen, "        .word $FFFF");
    /* Four parallel byte arrays rather than a packed table of four byte
       records: the site's entry number then indexes them with X directly,
       where the packed layout needed it scaled by four first. */
    {
        static const char *arrays[4] = {
            "rt_pair_table:", "rt_pair_srchi:", "rt_pair_dst:",
            "rt_pair_dsthi:"
        };
        int n = gen->npairs ? gen->npairs : 1;
        int k;
        for (k = 0; k < 4; k++) {
            raw(gen, arrays[k]);
            for (i = 0; i < n; i++) {
                char buffer[512];
                if (i >= gen->npairs)
                    snprintf(buffer, sizeof(buffer), "        .byte 0");
                else if (gen->pairs[i].is_const)
                    snprintf(buffer, sizeof(buffer), "        .byte $%02X",
                             gen->pairs[i].bytes[k]);
                else
                    snprintf(buffer, sizeof(buffer), "        .byte %c%s",
                             (k % 2) ? '>' : '<',
                             k < 2 ? gen->pairs[i].src : gen->pairs[i].dst);
                raw(gen, buffer);
            }
        }
    }

    raw(gen, "heap_start:");
    raw(gen, "");
}

Buf *generate(Program *program, int hires, int heap_hi, int heap_lo)
{
    Gen gen;
    int i, j;
    Buf *out;

    memset(&gen, 0, sizeof(gen));
    buf_init(&gen.text);
    gen.program = program;

    emit(&gen, "sei");
    emit(&gen, "cld");
    emit(&gen, "ldx #$FF");
    emit(&gen, "txs");
    /* The heap starts at the end of the image, unless the program asks for a
       higher start with --heap-start: oc1 keeps its own heap above the bitmap
       ($A000) because the code it compiles has to live below it. */
    if (heap_lo < 0) {
        emit(&gen, "lda #<heap_start");
        emit(&gen, "sta rt_heap");
        emit(&gen, "lda #>heap_start");
    } else {
        emit(&gen, "lda #$00");
        emit(&gen, "sta rt_heap");
        emit(&gen, "lda #$%02X", heap_lo);
    }
    emit(&gen, "sta rt_heap+1");
    /* The heap may grow to the screen ($BB80) in text mode, but only to the
       bitmap ($A000) when HIRES is used, and a program that keeps its own data
       in high memory can ask for a lower ceiling. */
    if (heap_hi < 0)
        heap_hi = hires ? 0xA0 : 0xBB;
    emit(&gen, "lda #$%02X", heap_hi);
    emit(&gen, "sta rt_heap_hi");
    emit(&gen, "lda #<data_table");
    emit(&gen, "sta rt_data_ptr");
    emit(&gen, "lda #>data_table");
    emit(&gen, "sta rt_data_ptr+1");
    emit(&gen, "lda #<rt_data_lines");
    emit(&gen, "sta rt_data_lines_ptr");
    emit(&gen, "lda #>rt_data_lines");
    emit(&gen, "sta rt_data_lines_ptr+1");
    emit(&gen, "jsr rt_init");
    emit(&gen, "jmp %s", first_line_label(&gen));

    for (i = 0; i < program->nlines; i++) {
        BLine *line = &program->lines[i];
        char buffer[32];
        snprintf(buffer, sizeof(buffer), "L_%d", line->number);
        label(&gen, buffer);
        for (j = 0; j < line->nstmts; j++)
            statement(&gen, line->stmts[j]);
    }
    if (gen.nfor)
        fail(program->lines[program->nlines - 1].number,
             "FOR without NEXT (%s)", gen.for_stack[gen.nfor - 1].var);
    if (gen.nrepeat)
        fail(gen.repeat_lines[gen.nrepeat - 1], "REPEAT without UNTIL");
    emit(&gen, "jmp rt_halt");

    gen_functions(&gen);

    for (i = 0; i < gen.njumps; i++) {
        int target = gen.jumps[i].target;
        int found = 0;
        for (j = 0; j < program->nlines; j++)
            if (program->lines[j].number == target)
                found = 1;
        if (!found)
            fail(gen.jumps[i].line, "GOTO/GOSUB to missing line %d", target);
    }

    raw(&gen, "");
    raw(&gen, "; ---- runtime ----");
    raw(&gen, RUNTIME_ASM);
    if (gen.uses_ext) {
        raw(&gen, "; ---- extras ----");
        raw(&gen, EXT_ASM);
    }
    if (gen.uses_math) {
        raw(&gen, "; ---- maths ----");
        raw(&gen, MATH_ASM);
    }

    emit_generated_data(&gen);

    out = xmalloc(sizeof(Buf));
    *out = gen.text;
    return out;
}

