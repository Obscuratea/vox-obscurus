# Vox and Vox Pro for Nix, built from this repository's source.
#   nix run github:Obscuratea/vox-obscurus/stable            Vox (stable = the newest release)
#   nix run github:Obscuratea/vox-obscurus/stable#vox-pro    Vox Pro
# The version comes from Cargo.toml and the crates from Cargo.lock, so a release needs no change here.
# VOX_NIX=1 gives the Nix build its own updater message, autostart entry and plugin folders.
{
  description = "Vox and Vox Pro: voice and audio mixer for PipeWire";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      # The license is free to use but not open source (unfree to Nix). Allowed here for Vox alone, so
      # nobody has to turn on unfree packages to install it.
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [ "vox-obscurus" "vox-pro" ];
      };
      inherit (pkgs) lib;
      version = (builtins.fromTOML (builtins.readFile ./Cargo.toml)).package.version;
      src = lib.cleanSourceWith {
        src = ./.;
        filter = path: type:
          let name = baseNameOf path; in
          !(builtins.elem name [ "target" "release" ".superpowers" "result" ]);
      };

      # cxx-qt looks for every Qt module next to qmake, and Nix keeps each module in its own folder: one merged Qt.
      qtEnv = pkgs.qt6.env "qt-vox" (with pkgs.qt6; [ qtdeclarative qtwayland qtsvg ]);

      mkVox = { pro }:
        let
          pname = if pro then "vox-pro" else "vox-obscurus";
          pkgdir = if pro then "pro/packaging" else "packaging";
        in
        pkgs.rustPlatform.buildRustPackage {
          inherit pname version src;
          cargoLock.lockFile = ./Cargo.lock;
          buildFeatures = lib.optionals pro [ "pro" ];

          nativeBuildInputs = with pkgs; [
            pkg-config cmake clang rustPlatform.bindgenHook qt6.wrapQtAppsHook
          ];
          buildInputs = with pkgs; [
            pipewire soundtouch libopus dbus
            qt6.qtbase qt6.qtdeclarative qt6.qtwayland qt6.qtsvg kdePackages.kwindowsystem
          ] ++ lib.optionals pro [ lilv lv2 serd sord sratom ];

          env = {
            VOX_NIX = "1";
            # Any x86-64 CPU, like the other packages (no AVX-512).
            RUSTFLAGS = "-C target-cpu=x86-64";
            # build.rs looks for KWindowSystem's headers in /usr/include.
            NIX_CFLAGS_COMPILE = "-I${pkgs.kdePackages.kwindowsystem.dev}/include/KF6/KWindowSystem -march=x86-64 -mtune=generic";
          };

          # Qt's setup hook sets QMAKE to qtbase alone, so this goes last.
          preBuild = "export QMAKE=${qtEnv}/bin/qmake";

          # The tests run in CI with Scripts/test.sh.
          doCheck = false;

          postInstall = ''
            ${lib.optionalString pro "mv $out/bin/vox-obscurus $out/bin/vox-pro"}
            install -Dm644 ${pkgdir}/${pname}.desktop $out/share/applications/${pname}.desktop
            install -Dm644 ${pkgdir}/${pname}.svg $out/share/icons/hicolor/scalable/apps/${pname}.svg
            install -Dm644 ${if pro then "pro/LICENSE" else "LICENSE"} $out/share/licenses/${pname}/LICENSE
            install -Dm644 ${if pro then "pro/THIRD_PARTY.txt" else "THIRD_PARTY.txt"} $out/share/licenses/${pname}/THIRD_PARTY.txt
          '';

          # Programs Vox runs: wpctl (default device), notify-send, curl (update check).
          qtWrapperArgs = [ "--prefix PATH : ${lib.makeBinPath (with pkgs; [ wireplumber libnotify curl ])}" ];

          meta = {
            description = "Voice and audio mixer for PipeWire" + lib.optionalString pro " (Pro: more channels and a plugin rack)";
            homepage = "https://github.com/Obscuratea/vox-obscurus";
            license = lib.licenses.unfree;
            mainProgram = pname;
            platforms = [ system ];
          };
        };
    in
    {
      packages.${system} = rec {
        vox = mkVox { pro = false; };
        vox-pro = mkVox { pro = true; };
        default = vox;
      };
    };
}
