{
  description = "rex-roar: Rex plugin and menu bar app that shows your coding agents' status";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAll = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

      # Same tools as .flox. Swift comes from Xcode, not Nix.
      devTools = pkgs: [
        pkgs.gnumake
        pkgs.shellcheck
        pkgs.stylua
        pkgs.lua51Packages.busted
        pkgs.lua51Packages.luacheck
      ];
    in
    {
      # The plugin files, plus roar-status, roar-usage and roar-list on bin/. On macOS, `app` is the
      # menu bar app from the latest release's zip: building it needs Xcode, so Nix doesn't.
      # The Release workflow writes nix/app.json after it attaches the zip.
      packages = forAll (
        pkgs:
        {
          default = pkgs.stdenvNoCC.mkDerivation {
            pname = "rex-roar";
            version = self.shortRev or self.dirtyShortRev or "dev";
            src = self;
            dontBuild = true;
            installPhase = ''
              mkdir -p $out/share/rex/rex-roar $out/bin
              cp -r init.lua lua bin $out/share/rex/rex-roar/
              ln -s $out/share/rex/rex-roar/bin/roar-status $out/bin/roar-status
              ln -s $out/share/rex/rex-roar/bin/roar-usage $out/bin/roar-usage
              ln -s $out/share/rex/rex-roar/bin/roar-list $out/bin/roar-list
            '';
            meta = {
              description = "Rex plugin that shows your coding agents' status";
              homepage = "https://github.com/sudovinh/rex-roar";
              license = pkgs.lib.licenses.mit;
            };
          };
        }
        // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
          app =
            let
              release = builtins.fromJSON (builtins.readFile ./nix/app.json);
            in
            pkgs.stdenvNoCC.mkDerivation {
              pname = "rex-roar-app";
              inherit (release) version;
              src = pkgs.fetchurl {
                url = "https://github.com/sudovinh/rex-roar/releases/download/v${release.version}/RexRoar-${release.version}.zip";
                inherit (release) hash;
              };
              nativeBuildInputs = [ pkgs.unzip ];
              sourceRoot = ".";
              # Changing any file would break the app's signature.
              dontFixup = true;
              installPhase = ''
                mkdir -p $out/Applications
                cp -R "Rex Roar.app" $out/Applications/
              '';
              meta = {
                description = "Menu bar app that shows the status of coding agents in Rex";
                homepage = "https://github.com/sudovinh/rex-roar";
                license = pkgs.lib.licenses.mit;
                platforms = pkgs.lib.platforms.darwin;
              };
            };
        }
      );

      apps = forAll (pkgs: {
        roar-status = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/roar-status";
          meta.description = "Send an agent status to Rex from its hooks";
        };
        roar-usage = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/roar-usage";
          meta.description = "Save Claude Code plan limits from its status line";
        };
        roar-list = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/roar-list";
          meta.description = "Print every agent's status in Rex once";
        };
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShellNoCC { packages = devTools pkgs; };
      });

      # What the Linux CI job runs: lint, Lua specs, script tests. roar_usage_test needs
      # macOS plutil, and the Swift tests need Xcode, so `make check` still covers those.
      checks = forAll (pkgs: {
        default =
          pkgs.runCommand "rex-roar-check"
            {
              nativeBuildInputs = devTools pkgs ++ [
                pkgs.git
                pkgs.python3
              ];
            }
            ''
              cp -r ${self} src && chmod -R u+w src && cd src
              export HOME=$TMPDIR
              luacheck .
              stylua --check .
              shellcheck -S warning install.sh uninstall.sh scripts/*.sh bin/roar-status bin/roar-usage bin/roar-list spec/*.sh
              busted
              sh spec/install_test.sh
              sh spec/roar_status_test.sh
              sh spec/roar_list_test.sh
              sh spec/next_version_test.sh
              touch $out
            '';
      });

      formatter = forAll (pkgs: pkgs.nixfmt);
    };
}
