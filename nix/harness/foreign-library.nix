# A C program that uses a `foreign-library`.
{ pkgs, penanceLib }:
let
  src = ../../tests/fixtures/foreign-library;
  library =
    (penanceLib.penanceProject {
      inherit src;
      # Only programs can be wrapped.
      runtimeInputs = [ pkgs.hello ];
    }).packages.adder.components."flib:adder";
in
pkgs.runCommandCC "penance-foreign-library" { } ''
  printf '%s\n' '#include <adder.h>' '#include <stdio.h>' \
    'int main(void) { adder_start(); printf("%d\n", adder_sum(2, 3)); adder_stop(); return 0; }' > main.c
  $CC -I${src}/adder/include main.c -L${library}/lib -ladder -Wl,-rpath,${library}/lib -o main
  test "$(./main)" = 105
  ${
    if pkgs.stdenv.hostPlatform.isDarwin then
      ''
        test -f ${library}/lib/libadder.4.2.3.dylib
      ''
    else
      ''
        test "$(readlink ${library}/lib/libadder.so)" = libadder.so.4.2.3
        readelf -d ${library}/lib/libadder.so | grep -F 'soname: [libadder.so.4]'
        # Not standalone, so the Haskell libraries stay outside.
        readelf -d ${library}/lib/libadder.so | grep -F 'NEEDED' | grep -F libHSbase
      ''
  }
  touch "$out"
''
