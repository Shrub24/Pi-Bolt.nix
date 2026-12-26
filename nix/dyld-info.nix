# `dyld_info -imports`, for the macOS build: scripts/lib/darwin_libsystem.py lists pi-bin's libSystem imports with
# `xcrun dyld_info -imports`, and dyld_info comes with Xcode, not with nixpkgs. The build's xcrun (xcbuild's) finds a tool on
# PATH, so this answers it there. It prints each imported symbol once, in dyld_info's own form, "<index>  <symbol>  (from
# <library>)", from the binds llvm-objdump reads out of the load commands (chained fixups included). On Pi-Bolt 1.6.0's
# runtime it gives the same 483 libSystem imports as Xcode 16's dyld_info.
#
# Only `-imports <file>` is answered: anything else fails, so a new use upstream shows up as a build error, not a wrong answer.
{
  writeShellApplication,
  llvm,
  gawk,
}:
writeShellApplication {
  name = "dyld_info";
  runtimeInputs = [
    llvm
    gawk
  ];
  text = ''
    if [ $# -ne 2 ] || [ "$1" != -imports ]; then
      echo "dyld_info (pi-bolt-nix): only '-imports <file>' is supported, not: $*" >&2
      exit 1
    fi
    file="$2"
    printf '%s [arm64]:\n' "$file"
    # Columns: segment section address pointer type addend dylib symbol. Weak and flat lookups name no single library.
    llvm-objdump --macho --dyld-info "$file" | awk '
      ($5 == "bind" || $5 == "weak-bind" || $5 == "lazy-bind") && NF >= 8 && !seen[$7 SUBSEP $8]++ {
        printf "      0x%04X  %s  (from %s)\n", n++, $8, $7
      }
    '
  '';
}
