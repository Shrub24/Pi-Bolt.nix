# The Pi-Bolt runtime: the patched Bun and WebKit the executable runs on, from the release nix/runtime-data.nix names, unpacked
# and given this system's dynamic linker. The compile that follows copies it as it is, so the engine is prepared once per system
# rather than once per executable.
{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  callPackage,
}:
let
  data = import ./runtime-data.nix;
  asset =
    data.assets.${stdenv.hostPlatform.system}
      or (throw "pi-bolt-runtime: no release asset for ${stdenv.hostPlatform.system}");
  updateRuntime = callPackage ./update-runtime.nix { };
  # Releases from 1.5.1 on are tagged pi-bolt-vX.Y.Z, earlier ones bolt-vX.Y.Z (Pi-Bolt's release_tag, scripts/lib/common.sh).
  tag = (if lib.versionAtLeast data.version "1.5.1" then "pi-bolt-v" else "bolt-v") + data.version;
in
stdenv.mkDerivation {
  pname = "pi-bolt-runtime";
  version = data.version;
  src = fetchurl {
    url = "https://github.com/opensec-git/Pi-Bolt/releases/download/${tag}/${asset.name}";
    inherit (asset) hash;
  };

  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [ patchelf ];
  dontConfigure = true;
  dontBuild = true;
  # The engine is an AOT image: stripping it or patching its ELF beyond the interpreter below damages it.
  dontStrip = true;
  dontPatchELF = true;

  # On macOS the engine is a Mach-O that loads the system's dyld as it is shipped: there is no interpreter to set, so the Linux
  # patchelf below is left out and the archive's ad-hoc signature stays valid.
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r . $out/
    chmod -R u+w $out
    # The compile links against this, and rewriting the compiled executable afterwards would damage its image.
    ${lib.optionalString stdenv.hostPlatform.isLinux "patchelf --set-interpreter ${stdenv.cc.bintools.dynamicLinker} $out/bun"}
    runHook postInstall
  '';

  passthru = {
    inherit (data) stamp assets;
    # A shared update workflow runs `nix-update --use-update-script` on this attribute: the version, every platform's hash and
    # the stamp move together, which nix-update on its own cannot do (scripts/update-runtime.sh).
    updateScript = [ (lib.getExe updateRuntime) ];
  };
}
