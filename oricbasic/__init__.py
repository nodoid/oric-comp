"""A BASIC cross compiler for the Oric-1, Oric Atmos and Oric Stratos.

The public entry point is :func:`oricbasic.compiler.compile_text`, which turns
BASIC source into a 6502 machine code image ready to load at $0500.

Written by Paul F. Johnson. Licence: DILLIGAF (see LICENSE).
"""

__version__ = "1.0.0"
__author__ = "Paul F. Johnson"
__license__ = "DILLIGAF"
