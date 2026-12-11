/* asmdump: assemble a 6502 source file and print it as BASIC DATA lines.
 *
 *   asmdump file.asm org
 *
 * The bytes are printed 16 to a line, ready to paste into an Oric BASIC
 * program that POKEs them somewhere, and every label is listed with its
 * address so the program can call into the code.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "oc.h"

static char *slurp(const char *path)
{
    FILE *f = fopen(path, "rb");
    long size;
    char *text;

    if (!f) {
        fprintf(stderr, "asmdump: cannot open %s\n", path);
        exit(1);
    }
    fseek(f, 0, SEEK_END);
    size = ftell(f);
    fseek(f, 0, SEEK_SET);
    text = malloc((size_t)size + 1);
    if (!text || fread(text, (size_t)size, 1, f) != 1) {
        fprintf(stderr, "asmdump: cannot read %s\n", path);
        exit(1);
    }
    text[size] = 0;
    fclose(f);
    return text;
}

int main(int argc, char **argv)
{
    char *source;
    AsmResult result;
    int org, i;

    if (argc < 3) {
        fprintf(stderr, "usage: asmdump file.asm org\n");
        return 1;
    }
    org = (int)strtol(argv[2], NULL, 0);
    source = slurp(argv[1]);
    result = assemble_text(source, org);
    if (!result.code) {
        fprintf(stderr, "asmdump: assembly failed\n");
        return 1;
    }

    printf("; %s assembled at $%04X, %d bytes\n", argv[1], org, result.size);
    for (i = 0; i < result.size; i++) {
        if ((i % 16) == 0)
            printf("%sDATA ", i ? "\n" : "");
        printf("%d", result.code[i]);
        if ((i % 16) != 15 && i != result.size - 1)
            printf(",");
    }
    printf("\n");

    printf("; labels\n");
    for (i = 3; i < argc; i++) {
        int value = symbol_lookup(&result, argv[i]);
        printf(";   %-16s $%04X (%d)\n", argv[i], value, value);
    }
    return 0;
}
