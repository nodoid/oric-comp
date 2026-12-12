/* oc: compile Oric BASIC into a machine code tape image. */
#include "oc.h"

#include <sys/stat.h>
#include <sys/types.h>

static char *read_file(const char *path)
{
    FILE *handle = fopen(path, "rb");
    long length;
    char *text;

    if (!handle) {
        fprintf(stderr, "oc: %s: cannot open\n", path);
        exit(1);
    }
    fseek(handle, 0, SEEK_END);
    length = ftell(handle);
    fseek(handle, 0, SEEK_SET);
    if (length < 0) {
        fclose(handle);
        fprintf(stderr, "oc: %s: cannot read\n", path);
        exit(1);
    }
    text = xmalloc((size_t)length + 1);
    if (length && fread(text, 1, (size_t)length, handle) != (size_t)length) {
        fclose(handle);
        fprintf(stderr, "oc: %s: cannot read\n", path);
        exit(1);
    }
    text[length] = 0;
    fclose(handle);
    return text;
}

static void write_file(const char *path, const void *data, size_t size)
{
    FILE *handle = fopen(path, "wb");
    if (!handle) {
        fprintf(stderr, "oc: %s: cannot write\n", path);
        exit(1);
    }
    if (size && fwrite(data, 1, size, handle) != size) {
        fclose(handle);
        fprintf(stderr, "oc: %s: cannot write\n", path);
        exit(1);
    }
    fclose(handle);
}

static void make_directories(const char *path)
{
    char *copy = xstrdup(path);
    char *pos;
    for (pos = copy + 1; *pos; pos++) {
        if (*pos == '/') {
            *pos = 0;
#ifdef _WIN32
            _mkdir(copy);
#else
            mkdir(copy, 0777);
#endif
            *pos = '/';
        }
    }
    free(copy);
}

static char *default_name(const char *path)
{
    const char *base = strrchr(path, '/');
    const char *dot;
    char *out;
    size_t i, n = 0;

    base = base ? base + 1 : path;
    dot = strrchr(base, '.');
    out = xmalloc(strlen(base) + 1);
    for (i = 0; base[i] && (!dot || base + i < dot); i++)
        if (isalnum((unsigned char)base[i]))
            out[n++] = (char)toupper((unsigned char)base[i]);
    out[n] = 0;
    if (!n) {
        free(out);
        return xstrdup("PROGRAM");
    }
    if (n > 17)
        out[17] = 0;
    return out;
}

static int uses_hires(Source *src)
{
    int i, j;
    for (i = 0; i < src->nlines; i++)
        for (j = 0; j < src->lines[i].ntok; j++)
            if (src->lines[i].toks[j].kind == TK_KW &&
                strcmp(src->lines[i].toks[j].text, "HIRES") == 0)
                return 1;
    return 0;
}

int main(int argc, char **argv)
{
    const char *source_path = NULL;
    const char *output = NULL;
    const char *name = NULL;
    const char *asm_path = NULL;
    const char *bin_path = NULL;
    int autorun = 1;
    int i;
    Source src;
    Program program;
    Buf *assembly;
    AsmResult result;
    Buf tape;
    char *source_text;
    int size;
    int hires;
    int heap_hi = -1;
    int heap_lo = -1;

    for (i = 1; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "-o") == 0 || strcmp(arg, "--output") == 0) {
            if (++i >= argc)
                fail(-1, "missing argument for %s", arg);
            output = argv[i];
        } else if (strncmp(arg, "--output=", 9) == 0) {
            output = arg + 9;
        } else if (strcmp(arg, "--name") == 0) {
            if (++i >= argc)
                fail(-1, "missing argument for --name");
            name = argv[i];
        } else if (strncmp(arg, "--name=", 7) == 0) {
            name = arg + 7;
        } else if (strcmp(arg, "--asm") == 0) {
            if (++i >= argc)
                fail(-1, "missing argument for --asm");
            asm_path = argv[i];
        } else if (strncmp(arg, "--asm=", 6) == 0) {
            asm_path = arg + 6;
        } else if (strcmp(arg, "--bin") == 0) {
            if (++i >= argc)
                fail(-1, "missing argument for --bin");
            bin_path = argv[i];
        } else if (strncmp(arg, "--bin=", 6) == 0) {
            bin_path = arg + 6;
        } else if (strcmp(arg, "--no-autorun") == 0) {
            autorun = 0;
        } else if (strcmp(arg, "-h") == 0 || strcmp(arg, "--help") == 0) {
            printf("usage: oc PROGRAM.bas [-o OUT.tap] [--name NAME] "
                   "[--asm LISTING] [--bin IMAGE] [--no-autorun] [--heap HH] "
                   "[--heap-start HH]\n");
            return 0;
        } else if (strcmp(arg, "--heap") == 0) {
            if (++i >= argc)
                fail(-1, "--heap needs a value");
            heap_hi = (int)strtol(argv[i], NULL, 0);
            if (heap_hi < 1 || heap_hi > 0xFF)
                fail(-1, "--heap must be 1..255");
        } else if (strcmp(arg, "--heap-start") == 0) {
            if (++i >= argc)
                fail(-1, "--heap-start needs a value");
            heap_lo = (int)strtol(argv[i], NULL, 0);
            if (heap_lo < 1 || heap_lo > 0xFE)
                fail(-1, "--heap-start must be 1..254");
        } else if (arg[0] == '-' && arg[1]) {
            fail(-1, "unknown option %s", arg);
        } else if (!source_path) {
            source_path = arg;
        } else {
            fail(-1, "more than one source file given");
        }
    }
    if (!source_path)
        fail(-1, "no source file given");
    if (heap_lo >= 0 && heap_hi >= 0 && heap_lo >= heap_hi)
        fail(-1, "--heap-start ($%02X00) must be below --heap ($%02X00)",
             heap_lo, heap_hi);

    source_text = read_file(source_path);
    src = lex(source_text);
    program = parse(&src);
    hires = uses_hires(&src);
    assembly = generate(&program, hires, heap_hi, heap_lo);
    result = assemble_text(assembly->data, ORG);

    size = result.size;
    if (ORG + size > IMAGE_LIMIT)
        fail(-1, "program is too large: %d bytes, the compiler allows %d",
             size, IMAGE_LIMIT - ORG);
    if (ORG + size > HIRES_LIMIT && hires)
        fail(-1,
             "program is too large for HIRES: %d bytes, but the bitmap starts "
             "at $A000 and would overwrite the code, so a HIRES program may "
             "use at most %d bytes (%d over)",
             size, HIRES_LIMIT - ORG, ORG + size - HIRES_LIMIT);

    {
        char *default_output = NULL;
        if (!output) {
            const char *dot = strrchr(source_path, '.');
            size_t len = dot ? (size_t)(dot - source_path) : strlen(source_path);
            default_output = xmalloc(len + 5);
            memcpy(default_output, source_path, len);
            strcpy(default_output + len, ".tap");
            output = default_output;
        }
        if (!name)
            name = default_name(source_path);

        buf_init(&tape);
        if (build_tap(name, result.code, size, ORG, autorun, &tape) != 0)
            return 1;
        make_directories(output);
        write_file(output, tape.data, tape.len);

        if (asm_path) {
            make_directories(asm_path);
            write_file(asm_path, assembly->data, assembly->len);
        }
        if (bin_path) {
            make_directories(bin_path);
            write_file(bin_path, result.code, (size_t)size);
        }

        printf("oc: %s -> %s\n", source_path, output);
        printf("    tape name   %s\n", name);
        printf("    load/run at $%04X-$%04X (%d bytes)\n", ORG,
               ORG + size - 1, size);
        printf("    in Oricutron: insert the tape (it autoruns); on a real "
               "Oric: CLOADM\"\"\n");
        free(default_output);
    }
    return 0;
}
