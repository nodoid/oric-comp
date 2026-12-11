PYTHON ?= python3
BUILD := build
EXAMPLES := $(wildcard examples/*.bas)
TARGETS := $(patsubst examples/%.bas,$(BUILD)/%.tap,$(EXAMPLES))

.PHONY: all test clean examples

all: examples

examples: $(TARGETS)

$(BUILD)/%.tap: examples/%.bas oc.py $(wildcard oricbasic/*.py oricbasic/*.asm)
	@mkdir -p $(BUILD)
	$(PYTHON) oc.py $< -o $@ --asm $(BUILD)/$*.asm --bin $(BUILD)/$*.bin

test:
	$(PYTHON) -m unittest discover -s tests -v

clean:
	rm -rf $(BUILD)
	find . -name '__pycache__' -type d -prune -exec rm -rf {} +
