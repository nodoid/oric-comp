CC ?= cc
CFLAGS ?= -O2 -std=c99 -Wall -Wextra -Isrc
LDLIBS ?= -lm
BUILD := build
EXAMPLES := $(wildcard examples/*.bas)
TARGETS := $(patsubst examples/%.bas,$(BUILD)/%.tap,$(EXAMPLES))
OBJ := $(BUILD)/lex.o $(BUILD)/parse.o $(BUILD)/asm.o $(BUILD)/gen.o \
       $(BUILD)/main.o $(BUILD)/rt_blob.o $(BUILD)/math_blob.o \
       $(BUILD)/ext_blob.o
OC := $(BUILD)/oc

.PHONY: all test clean examples emulator mini

all: examples $(OC)

examples: $(OC) $(TARGETS)

$(OC): $(OBJ)
	$(CC) $(CFLAGS) -o $@ $(OBJ) $(LDLIBS)

$(BUILD)/%.o: src/%.c src/oc.h | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

# The 6502 runtime and maths library are assembled into every image, so they
# are embedded in the compiler binary as C string literals at build time.
$(BUILD)/rt_blob.c: asm/runtime.asm | $(BUILD)
	{ printf 'const char *RUNTIME_ASM =\n'; \
	  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/"/' -e 's/$$/\\n"/' $<; \
	  printf ';\n'; } > $@

$(BUILD)/math_blob.c: asm/math.asm | $(BUILD)
	{ printf 'const char *MATH_ASM =\n'; \
	  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/"/' -e 's/$$/\\n"/' $<; \
	  printf ';\n'; } > $@

$(BUILD)/ext_blob.c: asm/ext.asm | $(BUILD)
	{ printf 'const char *EXT_ASM =\n'; \
	  sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/"/' -e 's/$$/\\n"/' $<; \
	  printf ';\n'; } > $@

$(BUILD)/%.tap: examples/%.bas $(OC)
	@mkdir -p $(BUILD)
	$(OC) $< -o $@ --asm $(BUILD)/$*.asm --bin $(BUILD)/$*.bin

$(BUILD):
	mkdir -p $(BUILD)

test: $(OC)
	sh tests/run-tests.sh

# The screen checks in the test suite need an Oricutron with the oc test hooks
# (ORIC_RUN, ORIC_DUMP, ORIC_PEEK, ORIC_MARK, ORIC_RENDER).  It is vendored
# under vendor/, which git ignores, and its ROMs come from an installed copy.
ORICUTRON_ROMDIR ?= /Applications/Oricutron/roms

emulator:
	@test -d vendor/oricutron || git clone --depth 1 https://github.com/nodoid/oricutron vendor/oricutron
	@cd vendor/oricutron && if git apply --check ../../tools/oricutron-oc-hooks.patch 2>/dev/null; then \
	  git apply ../../tools/oricutron-oc-hooks.patch && echo "applied tools/oricutron-oc-hooks.patch"; \
	else echo "oc test hooks already applied"; fi
	cmake -S vendor/oricutron -B vendor/oricutron/cbuild -DUSE_SDL2=ON
	cmake --build vendor/oricutron/cbuild -j8
	cp vendor/oricutron/cbuild/Oricutron-sdl2 vendor/oricutron/oricutron
	@if [ -d "$(ORICUTRON_ROMDIR)" ]; then \
	  chmod -f +w vendor/oricutron/roms/*.rom 2>/dev/null; \
	  cp -f $(ORICUTRON_ROMDIR)/*.rom vendor/oricutron/roms/ || true; \
	fi

# Assemble asm/mini.asm and print it as BASIC DATA lines (for oric/oc1.bas).
# The library is poked at $9C00, just below the bitmap, and is 867 bytes.
mini: $(BUILD)/asmdump
	$(BUILD)/asmdump asm/mini.asm 39936 mini_cls mini_newline mini_putc \
	  mini_print_str mini_print_num mini_div mini_mod mini_mul mini_hires \
	  mini_text mini_curset mini_curmov mini_plot mini_plot_here mini_draw \
	  mini_call

$(BUILD)/asmdump: tools/asmdump.c $(BUILD)/asm.o $(BUILD)/lex.o | $(BUILD)
	$(CC) $(CFLAGS) -o $@ tools/asmdump.c $(BUILD)/asm.o $(BUILD)/lex.o $(LDLIBS)

clean:
	rm -f $(BUILD)/*.o $(BUILD)/*_blob.c $(BUILD)/oc
	rm -f $(BUILD)/*.tap $(BUILD)/*.asm $(BUILD)/*.bin
