# The runtime's data: the release, the stamp of its engine, and the archive each platform uses with the sha256 the release's
# signed SHA256SUMS gives it. scripts/update-runtime.sh is the only writer; nix/runtime.nix builds from it, and flake.nix takes
# its platform list from it.
{
  version = "1.7.2";
  stamp = "50b837c76c76e482";
  assets = {
    x86_64-linux = {
      name = "pi-bolt-runtime-linux-x64.tar.gz";
      hash = "sha256-PjXyMjY8uIwR2cR1luVO4pdF75viTer5gMJXoEnvTWU=";
    };
    aarch64-linux = {
      name = "pi-bolt-runtime-linux-arm64.tar.gz";
      hash = "sha256-Wqx7l3g+iSeO9sCCaTMlsl9vP0Xv+J6Q1SW24qiWbcA=";
    };
    aarch64-darwin = {
      name = "pi-bolt-runtime-darwin-arm64.tar.gz";
      hash = "sha256-d1QZFbcehqRfD1NeADs0JGipiPNrePKkVxM0olVeQYw=";
    };
  };
}
