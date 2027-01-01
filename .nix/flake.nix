{
  description = "Reproducible Linux/NixOS development shell for bloodshot (Blood 0.0.30 + wgpu-native v29 + FFmpeg NVENC)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/04906337b6d53e8bb0eaf0470ae9f070a4d4eb55";
  };

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      lib = pkgs.lib;

      bloodVersion = "0.0.30";
      bloodSha = "c28f09053cb2fdabfd3bd6ee6aa8222ad3614309";

      bloodSrc = pkgs.fetchurl {
        url = "https://github.com/anomalyco/blood/archive/${bloodSha}.tar.gz";
        sha256 = "39f95ef60700209a4df1aeeafbdec9ff245df5aa92a552646ff920bee9222ed2";
      };

      bloodToolchain = pkgs.stdenvNoCC.mkDerivation {
        pname = "blood-toolchain";
        version = "${bloodVersion}-nixos";
        src = pkgs.fetchurl {
          url = "https://github.com/anomalyco/blood/releases/download/v${bloodVersion}/blood-${bloodVersion}-linux-x86_64.tar.gz";
          sha256 = "634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab";
        };
        dontUnpack = true;
        dontFixup = true;
        hardeningDisable = [ "all" ];
        nativeBuildInputs = [ pkgs.patchelf pkgs.llvmPackages_21.clang pkgs.llvmPackages_21.bintools ];
        installPhase = ''
          runHook preInstall
          mkdir -p "$out/bin"
          seed_dir="$TMPDIR/blood-seed"
          mkdir -p "$seed_dir"
          tar -xzf "$src" -C "$seed_dir" blood blood-dev
          chmod +x "$seed_dir/blood" "$seed_dir/blood-dev"
          interp="$(cat ${pkgs.stdenv.cc}/nix-support/dynamic-linker)"
          patchelf --set-interpreter "$interp" "$seed_dir/blood"
          patchelf --set-interpreter "$interp" "$seed_dir/blood-dev"

          # Unpack pinned v0.0.30 source and apply two upstream Linux/NixOS external-package fixes:
          # 1. Admit /nix/store/**/include trees for external allow_ffi packages (anomalyco/blood#1775).
          # 2. Skip -fno-gnu-inline-asm for first-party `ui` (UI_LINUX_DEP_LIB .deplibs, anomalyco/blood#229).
          src_work="$TMPDIR/blood-src"
          mkdir -p "$src_work"
          tar -xzf "${bloodSrc}" -C "$src_work" --strip-components=1
          paths_file="$src_work/compiler/emit/native/probe/paths.blood"
          compile_file="$src_work/compiler/emit/native/compile.blood"
          probe_file="$src_work/compiler/emit/native/probe.blood"
          grep -qF 'for base in ["/usr/lib", "/usr/lib64", "/usr/local/lib"]' "$paths_file"
          sed -i 's|for base in \["/usr/lib", "/usr/lib64", "/usr/local/lib"\]|for base in ["/usr/lib", "/usr/lib64", "/usr/local/lib", "/nix/store"]|' "$paths_file"
          grep -qF 'native_with_external_no_asm(jobs[k].flags, jobs[k].external)' "$compile_file"
          sed -i 's|native_with_external_no_asm(jobs\[k\].flags, jobs\[k\].external)|native_with_external_no_asm(jobs[k].flags, jobs[k].external \&\& jobs[k].pkg != "ui")|' "$compile_file"
          grep -qF 'native_with_external_no_asm(misses[k].flags, misses[k].external)' "$probe_file"
          sed -i 's|native_with_external_no_asm(misses\[k\].flags, misses\[k\].external)|native_with_external_no_asm(misses[k].flags, misses[k].external \&\& misses[k].pkg != "ui")|' "$probe_file"
          grep -qF 'flags = native_with_external_no_asm(flags, true)' "$probe_file"
          sed -i 's|flags = native_with_external_no_asm(flags, true)|if s.pkg != "ui" { flags = native_with_external_no_asm(flags, true) }|' "$probe_file"

          cache_seed="$TMPDIR/blood-cache-seed"
          cache_out="$TMPDIR/blood-cache-out"
          mkdir -m 700 "$cache_seed" "$cache_out"
          (
            cd "$src_work"
            BLOOD_STD_STORE=0 BLOOD_CACHE_DIR="$cache_seed" BLOOD_CC="${pkgs.llvmPackages_21.clang}/bin/clang" \
              "$seed_dir/blood" build blood.drive.main -o "$out/bin/blood"
            BLOOD_STD_STORE=0 BLOOD_CACHE_DIR="$cache_out" BLOOD_CC="${pkgs.llvmPackages_21.clang}/bin/clang" \
              "$out/bin/blood" build --std-store "$out/bin/std-store"
          )
          cp "$seed_dir/blood-dev" "$out/bin/blood-dev"
          runHook postInstall
        '';
      };

      wgpuNative = pkgs.stdenvNoCC.mkDerivation {
        pname = "wgpu-native";
        version = "29.0.1.1";
        src = pkgs.fetchurl {
          url = "https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-x86_64-release.zip";
          sha256 = "0npcjzmpb3rlz2wws78dn1pf21vbmaz4icza0f6sj18h0w6dk94m";
        };
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.unzip pkgs.patchelf ];
        installPhase = ''
          runHook preInstall
          mkdir -p "$out"
          unzip -q "$src" -d "$out"
          rpath="${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.vulkan-loader pkgs.glibc ]}:/run/opengl-driver/lib"
          patchelf --set-rpath "$rpath" "$out/lib/libwgpu_native.so"
          runHook postInstall
        '';
      };

      fontsConf = pkgs.writeText "bloodshot-fonts-linux.conf" ''
        <?xml version="1.0"?>
        <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
        <fontconfig>
          <match target="pattern">
            <test qual="any" name="family"><string>sans-serif</string></test>
            <edit name="family" mode="prepend" binding="strong">
              <string>Noto Sans</string>
              <string>DejaVu Sans</string>
            </edit>
          </match>
          <match target="pattern">
            <test qual="any" name="family"><string>sans serif</string></test>
            <edit name="family" mode="prepend" binding="strong">
              <string>Noto Sans</string>
              <string>DejaVu Sans</string>
            </edit>
          </match>
          <match target="pattern">
            <test qual="any" name="family"><string>sans</string></test>
            <edit name="family" mode="prepend" binding="strong">
              <string>Noto Sans</string>
              <string>DejaVu Sans</string>
            </edit>
          </match>
          <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
          <dir>${pkgs.noto-fonts}/share/fonts</dir>
          <dir>${pkgs.dejavu_fonts}/share/fonts</dir>
          <dir>${pkgs.liberation_ttf}/share/fonts</dir>
          <dir prefix="xdg">bloodshot/fonts</dir>
        </fontconfig>
      '';

      runtimeLibs = [
        wgpuNative
        pkgs.ffmpeg-full
        pkgs.libGLU
        pkgs.libGL
        pkgs.fribidi
        pkgs.freetype
        pkgs.harfbuzz
        pkgs.fontconfig
        pkgs.cairo
        pkgs.libpng
        pkgs.libexif
        pkgs.zlib
        pkgs.icu
        pkgs.wayland
        pkgs.libxcb
        pkgs.libxkbcommon
        pkgs.dbus
        pkgs.vulkan-loader
        pkgs.stdenv.cc.cc.lib
      ];

      includeDirs = [
        "${wgpuNative}/include"
        "${pkgs.ffmpeg-full.dev}/include"
        "${pkgs.libGLU.dev}/include"
        "${pkgs.libGL.dev}/include"
        "${pkgs.fribidi.dev}/include"
        "${pkgs.fribidi.dev}/include/fribidi"
        "${pkgs.freetype.dev}/include"
        "${pkgs.freetype.dev}/include/freetype2"
        "${pkgs.harfbuzz.dev}/include"
        "${pkgs.harfbuzz.dev}/include/harfbuzz"
        "${pkgs.fontconfig.dev}/include"
        "${pkgs.cairo.dev}/include"
        "${pkgs.cairo.dev}/include/cairo"
        "${pkgs.libpng.dev}/include"
        "${pkgs.libexif}/include"
        "${pkgs.zlib.dev}/include"
        "${pkgs.icu.dev}/include"
        "${pkgs.wayland.dev}/include"
        "${pkgs.libxcb.dev}/include"
        "${pkgs.libxkbcommon.dev}/include"
        "${pkgs.dbus.dev}/include"
        "${pkgs.dbus.dev}/include/dbus-1.0"
        "${pkgs.dbus.lib}/lib/dbus-1.0/include"
      ];

      libSearchPath = lib.makeLibraryPath runtimeLibs;
      rpathFlags = lib.concatMapStringsSep " " (p: "-rpath ${lib.getLib p}/lib") runtimeLibs
        + " -rpath /run/opengl-driver/lib";
      extraIncludeFlags = lib.concatMapStringsSep " " (d: "-isystem ${d}") includeDirs;
      extraLibFlags = lib.concatMapStringsSep " " (p: "-L${lib.getLib p}/lib") runtimeLibs;
    in {
      packages.${system} = {
        blood = bloodToolchain;
        wgpu-native = wgpuNative;
      };

      lib.${system} = {
        inherit bloodVersion bloodSha bloodToolchain wgpuNative fontsConf runtimeLibs includeDirs;
      };

      devShells.${system}.default = (pkgs.mkShell.override { stdenv = pkgs.llvmPackages_21.stdenv; }) {
        name = "bloodshot-dev";
        hardeningDisable = [ "all" ];

        nativeBuildInputs = [
          bloodToolchain
          pkgs.shaderc
          pkgs.pkg-config
          pkgs.rsync
          pkgs.util-linux
          pkgs.unzip
          pkgs.jq
          pkgs.curl
          pkgs.gawk
          pkgs.which
          pkgs.git
          pkgs.fontconfig
          pkgs.ffmpeg-full
          pkgs.imagemagick
          pkgs.vulkan-tools
        ];

        buildInputs = runtimeLibs ++ [
          pkgs.noto-fonts
          pkgs.dejavu_fonts
          pkgs.liberation_ttf
        ];

        BLOOD_BIN = "${bloodToolchain}/bin/blood";
        BLOOD_STD_STORE = "${bloodToolchain}/bin/std-store";
        WGPU_HOME = "${wgpuNative}";
        FONTCONFIG_FILE = "${fontsConf}";
        CC = "clang";
        BLOOD_CC = "clang";

        shellHook = ''
          export BLOOD_BIN="''${BLOOD_BIN:-${bloodToolchain}/bin/blood}"
          export BLOOD_STD_STORE="''${BLOOD_STD_STORE:-${bloodToolchain}/bin/std-store}"
          export WGPU_HOME="''${WGPU_HOME:-${wgpuNative}}"
          export FONTCONFIG_FILE="''${FONTCONFIG_FILE:-${fontsConf}}"
          export CC="''${CC:-clang}"
          export BLOOD_CC="''${BLOOD_CC:-clang}"

          export CPATH="${lib.concatStringsSep ":" includeDirs}''${CPATH:+:$CPATH}"
          export LIBRARY_PATH="${libSearchPath}''${LIBRARY_PATH:+:$LIBRARY_PATH}"
          export LD_LIBRARY_PATH="${libSearchPath}:/run/opengl-driver/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          export NIX_CFLAGS_COMPILE="''${NIX_CFLAGS_COMPILE:-} ${extraIncludeFlags}"
          export NIX_LDFLAGS="''${NIX_LDFLAGS:-} ${extraLibFlags} ${rpathFlags}"

          # Blood 0.0.23+ requires BLOOD_CACHE_DIR outside the checkout with 0700 permissions.
          if [[ -z "''${BLOOD_CACHE_DIR:-}" ]]; then
            _bs_cache_base="''${MR_ROBOT_SCRATCH:-''${XDG_CACHE_HOME:-$HOME/.cache}}"
            export BLOOD_CACHE_DIR="''${_bs_cache_base}/bloodshot-blood-0.0.30-cache"
          fi
          mkdir -p "$BLOOD_CACHE_DIR"
          chmod 700 "$BLOOD_CACHE_DIR"

          if [[ -z "''${BLOOD_PKG_CACHE:-}" ]]; then
            export BLOOD_PKG_CACHE="''${BLOOD_CACHE_DIR}/pkgs"
          fi
          mkdir -p "$BLOOD_PKG_CACHE"
        '';
      };
    };
}
