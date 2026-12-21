{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.i18n.inputMethod;
  dm = config.services.displayManager;
  perSession = cfg.bySession != { };
  sessions = dm.sessionData.sessionNames or [ ];
  unknownSessions = lib.subtractLists sessions (lib.attrNames cfg.bySession);
  packages =
    if perSession then lib.attrValues cfg.packages else lib.optional (cfg.package != null) cfg.package;
  fallback = if cfg.type == null then { } else cfg.frameworks.${cfg.type};

  session = import ./session.nix { inherit config lib pkgs; };

  allowedTypes = lib.types.enum [
    "ibus"
    "fcitx5"
    "nabi"
    "uim"
    "kime"
  ];

  gtkCache =
    version: gtk:
    pkgs.runCommand "gtk${version}-immodule.cache"
      {
        preferLocalBuild = true;
        allowSubstitutes = false;
        buildInputs = packages ++ [ gtk ];
        disallowedReferences = [ (lib.getDev gtk) ];
      }
      ''
        mkdir -p $out/etc/gtk-${version}.0/
        GTK_PATH=${lib.makeSearchPath "lib/gtk-${version}.0/" packages} ${pkgs.stdenv.hostPlatform.emulator pkgs.buildPackages} gtk-query-immodules-${version}.0 > $out/etc/gtk-${version}.0/immodules.cache
      '';
in
{
  options.i18n = {
    inputMethod = {
      enable = lib.mkEnableOption "an additional input method type" // {
        default = cfg.enabled != null || perSession;
        defaultText = lib.literalMD "`true` if `bySession` is non-empty or the deprecated option `enabled` is set, false otherwise";
      };

      enabled = lib.mkOption {
        type = lib.types.nullOr allowedTypes;
        default = null;
        example = "fcitx5";
        description = "Deprecated - use `type` and `enable = true` instead";
      };

      type = lib.mkOption {
        type = lib.types.nullOr allowedTypes;
        default = cfg.enabled;
        defaultText = lib.literalMD "The value of the deprecated option `enabled`, defaulting to null";
        example = "fcitx5";
        description = ''
          Select the default input method. Sessions listed in
          {option}`i18n.inputMethod.bySession` override this choice.

          Input methods are specially used to input Chinese, Japanese and Korean characters.

          Currently the following input methods are available in NixOS:

          - ibus: The intelligent input bus, extra input engines can be added using `i18n.inputMethod.ibus.engines`.
          - fcitx5: The next generation of fcitx, addons (including engines, dictionaries, skins) can be added using `i18n.inputMethod.fcitx5.addons`.
          - nabi: A Korean input method based on XIM. Nabi doesn't support Qt 5.
          - uim: The universal input method, is a library with a XIM bridge. uim mainly support Chinese, Japanese and Korean.
          - kime: Korean IME.
        '';
      };

      bySession = lib.mkOption {
        type = lib.types.attrsOf allowedTypes;
        default = { };
        example = {
          gnome = "ibus";
          niri = "fcitx5";
        };
        description = ''
          Select an input method by display manager session name, as used by
          {option}`services.displayManager.defaultSession`. Other sessions use
          {option}`i18n.inputMethod.type`, or no additional input method if it is null.

          This applies to sessions launched from the session files provided by
          NixOS. A user's graphical sessions share the systemd user manager and
          D-Bus, so log out before switching sessions.
        '';
      };

      enabledTypes = lib.mkOption {
        internal = true;
        readOnly = true;
        type = lib.types.listOf allowedTypes;
        default = lib.unique (lib.optional (cfg.type != null) cfg.type ++ lib.attrValues cfg.bySession);
      };

      frameworks = lib.mkOption {
        internal = true;
        visible = false;
        default = { };
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              package = lib.mkOption { type = lib.types.package; };
              extraPackages = lib.mkOption {
                type = lib.types.listOf lib.types.package;
                default = [ ];
              };
              variables = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
              };
              sessionVariables = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
              };
              sessionCommands = lib.mkOption {
                type = lib.types.lines;
                default = "";
              };
            };
          }
        );
      };

      packages = lib.mkOption {
        internal = true;
        readOnly = true;
        type = lib.types.attrsOf lib.types.package;
        default = lib.mapAttrs (
          name: framework: if perSession then session.wrapPackage name framework else framework.package
        ) cfg.frameworks;
      };

      package = lib.mkOption {
        internal = true;
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = ''
          The default input method package.
        '';
      };

      enableGtk2 = lib.mkEnableOption "Gtk2 support";

      enableGtk3 = lib.mkEnableOption "Gtk3 support" // {
        default = true;
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.enabledTypes != [ ];
        message = "Set i18n.inputMethod.type or i18n.inputMethod.bySession when enabling input methods.";
      }
      {
        assertion = unknownSessions == [ ];
        message = ''
          Unknown display manager sessions in i18n.inputMethod.bySession: ${lib.concatStringsSep ", " unknownSessions}.
          Available sessions: ${lib.concatStringsSep ", " sessions}.
        '';
      }
    ];

    warnings =
      lib.optional (cfg.enabled != null)
        "i18n.inputMethod.enabled will be removed in a future release. Please use .type, and .enable = true instead";

    i18n.inputMethod.package = lib.mkIf (cfg.type != null) cfg.packages.${cfg.type};

    environment.systemPackages =
      lib.optionals (!perSession) (fallback.extraPackages or [ ])
      ++ packages
      ++ lib.optionals (pkgs.stdenv.hostPlatform.emulatorAvailable pkgs.buildPackages) (
        lib.optional cfg.enableGtk2 (gtkCache "2" pkgs.gtk2)
        ++ lib.optional cfg.enableGtk3 (gtkCache "3" pkgs.gtk3)
      );

    environment.variables = lib.mkIf (!perSession) (fallback.variables or { });
    environment.sessionVariables = lib.mkIf (!perSession) (fallback.sessionVariables or { });
    services.xserver.displayManager.sessionCommands = lib.mkIf (
      !perSession && (fallback.sessionCommands or "") != ""
    ) fallback.sessionCommands;

    services.displayManager.sessionWrappers = lib.mkIf perSession (
      lib.genAttrs sessions (name: session.wrapper (cfg.bySession.${name} or cfg.type))
    );
  };

  meta = {
    maintainers = [ ];
    doc = ./default.md;
  };

}
