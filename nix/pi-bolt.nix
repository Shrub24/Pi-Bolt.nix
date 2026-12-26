# Pi-Bolt, with the plugins a Nix expression chooses compiled in.
#
#   pi-bolt                                     this source, compiled for this system
#   pi-bolt.withPlugins (ps: [ ps.word-count ]) with plugins compiled in (from piBoltPlugins, or built anywhere)
#   pi-bolt.override { jit = true; }            the JIT build
#
# scripts/build-pi.sh builds the executable from the workspace (nix/workspace.nix) and the runtime nix/runtime.nix names.
# This package copies it and adds a PATH launcher, so a launcher change does not recompile, and both sit in one store path:
# Pi-Bolt finds its assets beside process.execPath.
args@{
  lib,
  stdenv,
  stdenvNoCC,
  callPackage,
  python3,
  rsync,
  autoPatchelfHook,
  writeText,
  runCommand,
  nodejs,
  libxcb,
  darwin,
  ripgrep,
  fd,
  # The runtime the release needs (nix/runtime.nix). Its version must be the release's.
  pi-bolt-runtime,
  # The release whose tag names the runtime's release.
  release,
  # What gets compiled. By default the release's source; override it to build another source with the same engine.
  source,
  piBoltPlugins,

  # Patches to the source, applied when the workspace builds, so evaluation still reads the unpatched input. They may touch
  # the files the workspace builds from (nix/source.nix) other than the manifests and lock, which evaluation reads.
  patches ? [ ],

  # Plugins to compile in: buildPiBoltPlugin derivations. Each is a built-in extension, builtin:<name>.
  plugins ? [ ],
  # One npm lock for the plugins' dependencies: a standalone npm project with each plugin as a workspace, as `update-plugin-lock`
  # writes it. A path to the file, or the parsed lock. It installs into plugins/node_modules, which a compiled plugin resolves
  # before Pi's own tree, so it is not tied to the release's lock. null leaves each plugin its own node_modules
  # (buildPiBoltPlugin's nodeModules). docs/PLUGINS.md, "npm dependencies".
  pluginLock ? null,
  # Launchers to install beside the executable: name → { env, path }. Each gets a `bin/<name>`, and the `pi` it runs is this
  # package's, so there is one copy of lib/pi-bolt and `pi-bolt doctor` counts each launcher as this installation. `pi-bolt` is
  # always present and can be overridden by name. `path` adds to the package's tools.
  launchers ? { },
  # The JIT build: compiled code as always, and run-time loaded extensions JIT-compiled too.
  jit ? false,
  # Fail when the source's engine stamp is not the runtime's. Set false to warn instead: the stamp also covers files that do not
  # affect this system (scripts/build-runtime.ps1), so a branch that edits only those could not be built otherwise.
  checkRuntimeStamp ? true,
  # Programs for every entrypoint: added to `runtimeInputs`, so a launcher gets them without repeating the base list.
  extraPackages ? [ ],
  # Programs Pi finds in PATH rather than downloading: rg and fd for its grep and find tools. Add wl-clipboard or xclip for
  # the clipboard with `extraPackages`; this list is the base, and overriding it replaces the defaults.
  runtimeInputs ? [
    ripgrep
    fd
  ],
}:
stdenvNoCC.mkDerivation (
  finalAttrs:
  let
    releaseVersion = lib.removeSuffix "\n" (builtins.readFile "${release.outPath}/VERSION");
    runtime =
      if pi-bolt-runtime.version == releaseVersion then
        pi-bolt-runtime
      else
        throw "pi-bolt: the runtime is ${pi-bolt-runtime.version}, the release is ${releaseVersion}: run nix run .#update-runtime -- ${releaseVersion}";
    runtimeStamp = runtime.passthru.stamp;

    sources = callPackage ./source.nix { inherit source; };

    # The version of the source compiled. The derivations that make the executable are named by it alone, so that a commit which
    # changes no build input leaves their store paths, and the caches that hold them, as they were.
    version = lib.removeSuffix "\n" (builtins.readFile "${source.outPath}/VERSION");
    # The launcher says whether it is the release, the way nixpkgs labels an unreleased build (0.9.5-unstable-2026-10-19).
    # lastModifiedDate is Nix's stamp of the input, YYYYMMDDhhmmss.
    date =
      let
        stamp = source.lastModifiedDate or (throw "pi-bolt: the source input has no lastModifiedDate");
      in
      "${lib.substring 0 4 stamp}-${lib.substring 4 2 stamp}-${lib.substring 6 2 stamp}";
    label =
      if (source.rev or null) == (release.rev or null) then version else "${version}-unstable-${date}";

    # The plugin lock (docs/PLUGINS.md, "npm dependencies"): its own npm project, so that a Pi-Bolt bump leaves it valid. The
    # members it declares are the plugins whose dependencies it installs.
    lock =
      if lib.isAttrs pluginLock then
        pluginLock
      else if pluginLock == null then
        null
      else
        builtins.fromJSON (builtins.readFile pluginLock);
    lockMembers =
      if lock == null then
        [ ]
      else
        map (key: lib.removePrefix "pbplugins/" key) (
          lib.filter (
            key: lib.hasPrefix "pbplugins/" key && !lib.hasInfix "/" (lib.removePrefix "pbplugins/" key)
          ) (lib.attrNames lock.packages)
        );
    # A member this package does not compile names a plugin set the lock was not written for: nothing stages it, and npm would
    # refuse the tree.
    notCompiled = lib.filter (member: !(byName ? ${member})) lockMembers;
    # The compiled plugins the lock installs for.
    lockedPlugins = lib.filter (plugin: lib.elem plugin.piBolt.name lockMembers) checkedClosure;
    # The set's npm tree, installed from the lock (plugin-set.nix): the compiled plugins the lock installs for.
    pluginSet =
      if pluginLock == null then
        null
      else
        assert lib.assertMsg (notCompiled == [ ])
          "pi-bolt: pluginLock has ${lib.concatStringsSep ", " notCompiled}, which this package does not compile; regenerate it with update-plugin-lock";
        callPackage ./plugin-set.nix {
          members = map (plugin: {
            name = plugin.piBolt.name;
            inherit plugin;
          }) lockedPlugins;
          packageLock = lock;
        };

    # The same plugins with the lock's tree within reach, for a settings file stock Pi reads: its loader resolves a local
    # package's imports from where the files are, and a plugin's own store path has no node_modules (the lock's tree lives at
    # the payload). Sources are copied under one root whose node_modules is that tree, so resolution walks out to it and a
    # package two plugins share is still one copy: only sources are duplicated, 12 KB in the check's fixture.
    runtimeSet =
      if pluginSet == null then
        null
      else
        runCommand "pi-bolt-runtime-set" { } (
          ''
            mkdir -p $out/pbplugins
            ln -s ${pluginSet}/node_modules $out/node_modules
          ''
          + lib.concatMapStrings (plugin: ''
            mkdir -p $out/pbplugins/${plugin.piBolt.name}
            cp -r --no-preserve=mode ${plugin}/. $out/pbplugins/${plugin.piBolt.name}/
            chmod -R u+w $out/pbplugins/${plugin.piBolt.name}
            ${lib.optionalString (lib.elem plugin lockedPlugins) ''
              if [ -d ${pluginSet}/pbplugins/${plugin.piBolt.name}/node_modules ]; then
                ln -s ${pluginSet}/pbplugins/${plugin.piBolt.name}/node_modules \
                  $out/pbplugins/${plugin.piBolt.name}/node_modules
              fi
            ''}
          '') lockedPlugins
        );
    # Where a shared settings file should point a plugin: the view above when it exists, otherwise the plugin itself, which
    # carries its own tree (packageLock, nodeModules).
    runtimeSources =
      # A lock whose member names match no compiled plugin would silently map nothing here, and a shared selection would
      # render store paths stock Pi cannot load. Forcing `pluginSet` runs the check that refuses such a lock.
      assert pluginLock == null || pluginSet != null;
      lib.mapAttrs' (name: _: lib.nameValuePair name "${runtimeSet}/pbplugins/${name}") (
        lib.listToAttrs (map (plugin: lib.nameValuePair plugin.piBolt.name plugin) lockedPlugins)
      );

    workspace = callPackage ./workspace.nix {
      src = sources.workspace;
      lockfileRoot = source.outPath;
      inherit version patches;
    };

    # Deduplicate identical derivations, not names: different patched versions must not silently replace one another.
    closure = builtins.genericClosure {
      startSet = map (plugin: {
        key = toString plugin;
        inherit plugin;
      }) finalAttrs.plugins;
      operator =
        { plugin, ... }:
        map (dep: {
          key = toString dep;
          plugin = dep;
        }) plugin.piBolt.dependencies;
    };
    byName = lib.groupBy (
      { plugin, ... }:
      plugin.piBolt.name
        or (throw "pi-bolt: ${plugin.name or "a plugin"} is not a buildPiBoltPlugin derivation")
    ) closure;
    conflicts = lib.attrNames (lib.filterAttrs (_: entries: lib.length entries > 1) byName);
    checkedClosure =
      assert lib.assertMsg (
        conflicts == [ ]
      ) "pi-bolt: different plugin derivations share a name: ${lib.concatStringsSep ", " conflicts}";
      map ({ plugin, ... }: plugin) closure;

    # Every plugin in the closure is staged once, so a dependency both registered and imported is one copy.
    registeredPlugins = lib.filter (
      plugin: lib.elem (toString plugin) (map toString finalAttrs.plugins)
    ) checkedClosure;

    # The manifest scripts/build-pi.sh --plugins reads: the same shape as examples/plugins/plugins.ts.
    manifest = writeText "plugins.ts" (
      ''
        // Generated by nix/pi-bolt.nix: the plugins a Nix expression compiles into Pi-Bolt.
        import type { InlineExtension } from "@earendil-works/pi-coding-agent";
      ''
      + lib.concatStrings (
        lib.imap0 (
          i: plugin:
          "import plugin_${toString i} from ${builtins.toJSON "./${plugin.piBolt.name}/${plugin.piBolt.entry}"};\n"
        ) registeredPlugins
      )
      + "\nconst plugins: InlineExtension[] = [\n"
      + lib.concatStrings (
        lib.imap0 (
          i: plugin:
          # `{ name, factory }`, as upstream's manifest: build-pi.sh then marks it built-in and replaceable, so an extension of
          # the same tools loaded at run time replaces it. `builtin: false` opts out.
          "\t{ name: ${builtins.toJSON plugin.piBolt.name}, factory: plugin_${toString i}${
            lib.optionalString (!plugin.piBolt.builtin) ", builtin: false"
          } },\n"
        ) registeredPlugins
      )
      + "];\n\nexport default plugins;\n"
    );

    # The set's tree, which a compiled plugin resolves before Pi's own (plugin-set.nix): a package two plugins share is one copy.
    # npm's links for the members are dropped: a plugin that imports a sibling by its package name declares it in `dependencies`,
    # and stagePlugins links that one.
    stagePluginSet = lib.optionalString (pluginLock != null) ''
      mkdir -p plugins
      if [ -d ${pluginSet}/node_modules ]; then
        cp -r --no-preserve=mode ${pluginSet}/node_modules plugins/node_modules
        chmod -R u+w plugins/node_modules
        find plugins/node_modules -maxdepth 2 -type l | while read -r link; do
          case "$(readlink "$link")" in *pbplugins/*) rm -f "$link" ;; esac
        done
      fi
    '';
    # Each plugin's tree, dereferenced into the manifest's folder. A plugin dependency is a link to its staged sibling, by a
    # path relative to the folder (the link sits in node_modules, one level per package-name part below the plugin).
    stagePlugins = lib.concatMapStrings (
      plugin:
      let
        name = plugin.piBolt.name;
        linked = lib.filter (dep: dep.piBolt.packageName != null) plugin.piBolt.dependencies;
      in
      ''
        mkdir -p plugins/${name}
        cp -r --no-preserve=mode ${plugin}/. plugins/${name}/
        chmod -R u+w plugins/${name}
      ''
      # What the set's lock installed for the plugin: the packages it needs another version of than its siblings, under its own
      # folder.
      + lib.optionalString (pluginLock != null && lib.elem plugin lockedPlugins) ''
        if [ -d ${pluginSet}/pbplugins/${name}/node_modules ]; then
          mkdir -p plugins/${name}/node_modules
          cp -r --no-preserve=mode ${pluginSet}/pbplugins/${name}/node_modules/. plugins/${name}/node_modules/
        fi
      ''
      + lib.concatMapStrings (
        dep:
        let
          package = dep.piBolt.packageName;
          up = lib.concatStrings (lib.replicate (1 + lib.length (lib.splitString "/" package)) "../");
        in
        ''
          rm -rf plugins/${name}/node_modules/${package}
          mkdir -p "$(dirname plugins/${name}/node_modules/${package})"
          ln -s ${up}${dep.piBolt.name} plugins/${name}/node_modules/${package}
        ''
      ) linked
    ) checkedClosure;

    # What check-dependencies.js verifies: each plugin's declared packages against what is staged for it.
    dependencySpec = writeText "plugin-dependencies.json" (
      builtins.toJSON (
        map (plugin: {
          name = plugin.piBolt.name;
          dir = "plugins/${plugin.piBolt.name}";
          skip = map (dep: dep.piBolt.packageName) (
            lib.filter (dep: dep.piBolt.packageName != null) plugin.piBolt.dependencies
          );
        }) checkedClosure
      )
    );

    workers = lib.concatMap (
      plugin: map (worker: "--plugin-worker ${plugin.piBolt.name}/${worker}") plugin.piBolt.workers
    ) checkedClosure;

    unwrapped = stdenv.mkDerivation ({
      pname = "pi-bolt-unwrapped";
      inherit version;
      # Without a source, stdenv's default is 1980-01-01, which the executable's build stamp would then print.
      SOURCE_DATE_EPOCH = toString source.lastModified;

      dontUnpack = true;
      nativeBuildInputs = [
        python3
        rsync
      ]
      ++ lib.optionals stdenv.hostPlatform.isLinux [ autoPatchelfHook ]
      ++ [ nodejs ]
      # The macOS tail of build-pi.sh makes a libSystem shim beside pi-bin (scripts/lib/darwin_libsystem.py): it lists imports
      # with Xcode's dyld_info, which nixpkgs lacks (nix/dyld-info.nix answers it), and signs what it makes with codesign.
      ++ lib.optionals stdenv.hostPlatform.isDarwin [
        (callPackage ./dyld-info.nix { })
        darwin.sigtool
      ];
      # The native module Pi's TUI loads to read the keyboard's modifiers under X11.
      buildInputs = lib.optionals stdenv.hostPlatform.isLinux [ libxcb ];

      preConfigure = ''
        # build-pi.sh writes into its tree, so the tree is a copy: the source, with the workspace's built packages over it.
        cp -a ${sources.compile}/. tree
        chmod -R u+w tree
        cp -a ${workspace}/. tree
        chmod -R u+w tree
      '';

      buildPhase = ''
        runHook preBuild
        # The runtime is an engine: a source that changes it (webkit, bun, their patches) needs a runtime of its own. Checked on
        # the store copy, since patchShebangs rewrites the scripts the stamp hashes.
        stamp=$(bash ${sources.compile}/scripts/runtime-stamp.sh)
        [ "$stamp" = ${runtimeStamp} ] || {
          echo "pi-bolt: this source's engine is not release ${releaseVersion}'s (source stamp $stamp, runtime stamp ${runtimeStamp}); a runtime built from that engine is needed, or checkRuntimeStamp = false" >&2
          ${if checkRuntimeStamp then "exit 1" else ":"}
        }
        # The scripts start with /usr/bin/env, which the build sandbox does not have.
        patchShebangs tree/scripts

        # The runtime derivation ships the engine unpacked and linked to this system's loader.
        cp -r ${runtime} runtime
        chmod -R u+w runtime
        ${lib.optionalString stdenv.hostPlatform.isx86_64 ''
          # From Bun 1.5, --cpu baseline targets bun-linux-x64-baseline, which Bun fetches as another executable to build on.
          # The base stays this runtime's engine, as it was when the target was the runtime's own: Bun takes it from its cache.
          export BUN_INSTALL_CACHE_DIR=$TMPDIR/bun-cache
          mkdir -p $BUN_INSTALL_CACHE_DIR
          cp runtime/bun $BUN_INSTALL_CACHE_DIR/bun-linux-x64-baseline-v$(runtime/bun --version)
        ''}

        ${lib.optionalString (finalAttrs.plugins != [ ]) ''
          ${stagePluginSet}
          ${stagePlugins}
          cp ${manifest} plugins/plugins.ts
          node ${./plugins/check-dependencies.js} ${nodejs}/lib/node_modules/npm/node_modules/semver plugins/node_modules tree/node_modules ${dependencySpec}
        ''}
        runHook postBuild
      '';

      # On macOS --cpu is native, the only build there is: code for every CPU with what Apple's M1 has, so it is as shareable
      # as Linux's baseline.
      installPhase = ''
        runHook preInstall
        mkdir -p $out/lib
        # --cpu baseline: code tuned for the builder's CPU could not be shared or substituted.
        PIBOLT_WORK=$TMPDIR/work \
          PIBOLT_BUN=$PWD/runtime/bun \
          PIBOLT_RUNTIME_STAMP=${runtimeStamp} \
          ./tree/scripts/build-pi.sh --cpu ${
            if stdenv.hostPlatform.isDarwin then "native" else "baseline"
          } --jit ${if jit then "on" else "off"} \
          ${
            lib.optionalString (
              finalAttrs.plugins != [ ]
            ) "--plugins $PWD/plugins/plugins.ts ${lib.concatStringsSep " " workers}"
          } \
          --out $out/lib/pi-bolt
        runHook postInstall
      '';

      # The executable is an AOT image: stripping or patching it damages it. Only the native modules are patched.
      dontStrip = true;
      dontPatchELF = true;
      dontAutoPatchelf = true;
      postFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
        autoPatchelf $out/lib/pi-bolt/native
      '';

      passthru = {
        plugins = finalAttrs.plugins;
        runtimeInputs = toolInputs;
      };
      meta = meta // {
        description = "${meta.description} (the compiled executable, without its launcher)";
      };
    });

    # The tools a selection needs beside the package's own, and a run-time plugin's tools. A launcher's PATH starts from this.
    runtimeInputsFor =
      plugins:
      lib.unique (
        runtimeInputs
        ++ extraPackages
        ++ lib.concatMap (plugin: plugin.piBolt.runtimeInputs) (
          lib.filter (plugin: plugin ? piBolt) plugins
        )
      );
    toolInputs = runtimeInputsFor finalAttrs.plugins;

    # One call for one selection: the settings keys and the tools the same selection needs. Defaults to the compiled set.
    settingsFor = callPackage ./settings.nix { };
    select =
      args:
      let
        selected = args.plugins or finalAttrs.plugins;
      in
      {
        settings = settingsFor.render (
          {
            compiled = finalAttrs.plugins;
            inherit runtimeSources;
          }
          // args
        );
        # The tools a launcher still lacks: its installed launchers already prepend `toolInputs` (see installPhase), so this is
        # the selected plugins' tools that the payload does not compile in.
        runtimeInputs = lib.subtractLists toolInputs (runtimeInputsFor selected);
      };

    mkLauncher = callPackage ./launcher.nix { };
    installedLaunchers = lib.mapAttrsToList (name: spec: {
      inherit name;
      launcher = mkLauncher {
        inherit name;
        env = spec.env or { };
        # `path` adds to the package's tools: adding a program to one launcher must not drop rg and fd from it.
        path = toolInputs ++ (spec.path or [ ]);
      };
    }) ({ pi-bolt = { }; } // launchers);

    meta = {
      description = "Pi, the coding agent, compiled ahead of time";
      homepage = "https://github.com/opensec-git/Pi-Bolt";
      # Pi-Bolt and Bun are MIT; the bundled WebKit is LGPL-2.0-or-later and BSD-2-Clause per file (THIRD_PARTY_NOTICES.md).
      license = [
        lib.licenses.mit
        lib.licenses.lgpl2Plus
        lib.licenses.bsd2
      ];
      platforms = builtins.attrNames runtime.passthru.assets;
      # The executable is compiled here from source; the runtime it links (Pi-Bolt's patched Bun, WebKit) is released as a binary.
      sourceProvenance = [
        lib.sourceTypes.fromSource
        lib.sourceTypes.binaryNativeCode
      ];
    };
  in
  {
    pname = "pi-bolt";
    version = label;
    inherit plugins;

    dontUnpack = true;

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib $out/bin
      cp -r ${unwrapped}/lib/pi-bolt $out/lib/pi-bolt
      chmod -R u+w $out/lib/pi-bolt
      # Beside the executable, not in bin/: `pi-bolt doctor` calls a launcher this installation's own only when it resolves to
      # the executable's folder. Each sets PATH and passes argv through unchanged.
      ${lib.concatMapStrings ({ name, launcher }: ''
        install -m 755 ${launcher} $out/lib/pi-bolt/${lib.escapeShellArg name}
        ln -s ../lib/pi-bolt/${lib.escapeShellArg name} $out/bin/${lib.escapeShellArg name}
      '') installedLaunchers}
      ln -s ../lib/pi-bolt/pi-bolt $out/bin/pi
      runHook postInstall
    '';

    dontStrip = true;
    dontPatchELF = true;

    doInstallCheck = true;
    installCheckPhase = ''
      runHook preInstallCheck
      # The AOT build reports its image under BUN_AOT_VERBOSE; the JIT build holds bytecode and has none (as build-pi.sh checks).
      said=$(HOME=$TMPDIR BUN_AOT_VERBOSE=1 $out/bin/pi --version 2>&1)
      ${
        if jit then
          "grep -q 'JIT on' <<< \"$said\""
        else
          "grep -Eq '\\[aot\\] image: [0-9]+ bytes' <<< \"$said\""
      }
      # The launcher resolves to the executable's own folder, which is what doctor checks (see installPhase).
      doctor=$(PI_OFFLINE=1 HOME=$TMPDIR PATH=$out/bin:$PATH $out/bin/pi-bolt doctor 2>&1 || true)
      grep -q '(this Pi-Bolt)' <<< "$doctor" || {
        echo "doctor does not report this installation as its own:"$'\n'"$doctor" >&2
        exit 1
      }
      # Each compiled-in plugin is in the executable: doctor lists it as builtin:<name>.
      ${lib.concatMapStrings (plugin: ''
        tr ', ' '\n\n' <<< "$doctor" | grep -qxF ${lib.escapeShellArg "builtin:${plugin.piBolt.name}"} || {
          echo "doctor does not list builtin:${plugin.piBolt.name}" >&2
          exit 1
        }
      '') (lib.filter (plugin: plugin.piBolt.builtin) finalAttrs.plugins)}
      runHook postInstallCheck
    '';

    passthru = {
      inherit
        unwrapped
        select
        ;
      plugins = finalAttrs.plugins;
      runtimeInputs = toolInputs;
      # Writes the lock `pluginLock` takes, for this package's plugins: a standalone npm project (nix/plugin-set.nix).
      updatePluginLock = callPackage ./update-plugin-lock.nix { };
      # Through callPackage again, so that the result carries `override` too: `(pi-bolt.withPlugins f).override { jit = true; }`.
      withPlugins = select: callPackage ./pi-bolt.nix (args // { plugins = select piBoltPlugins; });
    };

    meta = meta // {
      mainProgram = "pi-bolt";
    };
  }
)
