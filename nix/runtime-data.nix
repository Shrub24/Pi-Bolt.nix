# The runtime's data: the release, the stamp of its engine, and the archive each platform uses with the sha256 the release's
# signed SHA256SUMS gives it. scripts/update-runtime.sh is the only writer; nix/runtime.nix builds from it, and flake.nix takes
# its platform list from it.
{
  version = "1.4.9";
  stamp = "3154ff030b7855d8";
  assets = {
    x86_64-linux = {
      name = "pi-bolt-runtime-linux-x64.tar.gz";
      hash = "sha256-vh3gdMCDwPoFl00p9Nntw6lUK7gQxeEQWSnWGMPcWMc=";
    };
    aarch64-linux = {
      name = "pi-bolt-runtime-linux-arm64.tar.gz";
      hash = "sha256-yoCSdKehOvSo0lu9ePpMMLjIqYECzNcq1O1FRFWfUcs=";
    };
  };
}
