# Defines `hls_typecheck FILE...`, which checks files with HLS and fails if one has a
# type error. HLS itself counts such a file as one that worked.
''
  hls_typecheck() {
    timeout 300 haskell-language-server typecheck "$@" > "$TMPDIR/hls.log" 2>&1 || {
      cat "$TMPDIR/hls.log" >&2
      return 1
    }
    if grep -A 3 DiagnosticSeverity_Error "$TMPDIR/hls.log" >&2; then return 1; fi
    grep "($# files\? worked, 0 files failed)" "$TMPDIR/hls.log"
  }
''
