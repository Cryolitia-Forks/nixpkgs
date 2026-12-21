{
  config,
  pkgs,
  lib,
  ...
}:
let
  imcfg = config.i18n.inputMethod;
in
{
  config = lib.mkIf (imcfg.enable && lib.elem "nabi" imcfg.enabledTypes) {
    i18n.inputMethod.frameworks.nabi.package = pkgs.nabi;

    i18n.inputMethod.frameworks.nabi.variables = {
      GTK_IM_MODULE = "nabi";
      QT_IM_MODULE = "nabi";
      XMODIFIERS = "@im=nabi";
    };

    i18n.inputMethod.frameworks.nabi.sessionCommands = "${pkgs.nabi}/bin/nabi &";
  };
}
