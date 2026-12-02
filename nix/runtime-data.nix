# The runtime's data: the release, the stamp of its engine, and the archive each platform uses with the sha256 the release's
# signed SHA256SUMS gives it. scripts/update-runtime.sh is the only writer; nix/runtime.nix builds from it, and flake.nix takes
# its platform list from it.
{
  version = "1.4.0";
  stamp = "710691eb0ea6cd84";
  assets = {
    x86_64-linux = {
      name = "pi-bolt-runtime-linux-x64.tar.gz";
      hash = "sha256-x553yV/4ULC50tOJ0iW6aYcCN+dQBuzCbxu11Ynm/9I=";
    };
    aarch64-linux = {
      name = "pi-bolt-runtime-linux-arm64.tar.gz";
      hash = "sha256-q7fXPrtuCYL0N9UiJiONJ2mb3UhilODYJ3yy+zFvoMs=";
    };
  };
}
