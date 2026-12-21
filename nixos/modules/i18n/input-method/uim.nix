{
  config,
  pkgs,
  lib,
  ...
}:
let
  imcfg = config.i18n.inputMethod;
  cfg = imcfg.uim;
in
{
  options = {

    i18n.inputMethod.uim = {
      toolbar = lib.mkOption {
        type = lib.types.enum [
          "gtk"
          "gtk3"
          "gtk-systray"
          "gtk3-systray"
          "qt5"
        ];
        default = "gtk";
        example = "gtk-systray";
        description = ''
          selected UIM toolbar.
        '';
      };
    };

  };

  config = lib.mkIf (imcfg.enable && lib.elem "uim" imcfg.enabledTypes) {
    i18n.inputMethod.frameworks.uim.package = pkgs.uim;

    i18n.inputMethod.frameworks.uim.variables = {
      GTK_IM_MODULE = "uim";
      QT_IM_MODULE = "uim";
      XMODIFIERS = "@im=uim";
    };
    i18n.inputMethod.frameworks.uim.sessionCommands = ''
      ${pkgs.uim}/bin/uim-xim &
      ${pkgs.uim}/bin/uim-toolbar-${cfg.toolbar} &
    '';
  };
}
