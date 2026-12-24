# The runtime's data: the release, the stamp of its engine, and the archive each platform uses with the sha256 the release's
# signed SHA256SUMS gives it. scripts/update-runtime.sh is the only writer; nix/runtime.nix builds from it, and flake.nix takes
# its platform list from it.
{
  version = "1.6.0";
  stamp = "8a62a5b37189818b";
  assets = {
    x86_64-linux = {
      name = "pi-bolt-runtime-linux-x64.tar.gz";
      hash = "sha256-BuqF993RAhZXuMkxUILQ0intUoQX5EoaxyXZTeb5jSY=";
    };
    aarch64-linux = {
      name = "pi-bolt-runtime-linux-arm64.tar.gz";
      hash = "sha256-DnS27FTgdaMv0VNlVb5HQDaMqTGAiQFotqfuLiMGAlE=";
    };
    aarch64-darwin = {
      name = "pi-bolt-runtime-darwin-arm64.tar.gz";
      hash = "sha256-d1QZFbcehqRfD1NeADs0JGipiPNrePKkVxM0olVeQYw=";
    };
  };
}
