{
  config,
  lib,
  pkgs,
}:
let
  cfg = config.i18n.inputMethod;

  # Processes started by desktop autostart and by D-Bus are not necessarily
  # children of the session leader. Use the same selection for both.
  guard = pkgs.writeShellScript "input-method-guard" ''
    if [ "$NIXOS_INPUT_METHOD" != "$1" ]; then
      # Silently skip autostart. A successful D-Bus activation without a
      # name owner would leave clients waiting until the activation timeout.
      exit "$2"
    fi
    shift 2
    exec "$@"
  '';

  managedVariables = [
    "XMODIFIERS"
    "GTK_IM_MODULE"
    "QT_IM_MODULE"
    # gnome-session sets this for recent Qt versions when IBus is installed.
    "QT_IM_MODULES"
    "SKIP_FCITX_USER_PATH"
  ];
in
{
  wrapPackage =
    name: framework:
    pkgs.buildEnv {
      name = "${framework.package.name}-session";
      paths = [ framework.package ] ++ framework.extraPackages;
      # Keep the activation directories writable without modifying the original
      # packages or rebuilding the framework and its plugins.
      pathsToLink = [
        "/"
        "/etc/xdg/autostart"
        "/etc/xdg/Xwayland-session.d"
        "/share/dbus-1/services"
      ];
      postBuild = ''
        shopt -s nullglob
        for file in "$out/etc/xdg/autostart/"*.desktop; do
          sed -i 's|^Exec=|Exec=${guard} ${name} 0 |' "$file"
        done
        for file in "$out/share/dbus-1/services/"*.service; do
          sed -i 's|^Exec=|Exec=${guard} ${name} 1 |' "$file"
        done
        # IBus starts its XIM bridge separately when Xwayland starts.
        for file in "$out/etc/xdg/Xwayland-session.d/"*; do
          target=$(readlink "$file")
          printf '#!%s\nexec %s %s 0 "%s" "$@"\n' \
            ${pkgs.runtimeShell} ${guard} ${name} "$target" > "$file.new"
          chmod +x "$file.new"
          mv "$file.new" "$file"
        done
      '';
    };

  wrapper =
    method:
    let
      name = if method == null then "none" else method;
      framework = cfg.frameworks.${name} or { };
      variables =
        (framework.variables or { })
        // (framework.sessionVariables or { })
        // {
          NIXOS_INPUT_METHOD = name;
        };
      qtModule = variables.QT_IM_MODULE or "wayland";
    in
    pkgs.writeShellScript "input-method-${name}" ''
      # The previous graphical session may have left variables in the user
      # manager, even when the login shell has a clean environment.
      unset ${lib.concatStringsSep " " managedVariables}
      ${lib.concatMapAttrsStringSep "\n" (
        key: value: "export ${key}=${lib.escapeShellArg value}"
      ) variables}

      ${lib.optionalString (cfg.packages ? ibus && name != "ibus") ''
        # If ibus-daemon is installed, gnome-session fills in both Qt
        # variables independently, even when another framework was selected.
        if [[ ":''${XDG_CURRENT_DESKTOP}:" == *:GNOME:* ]]; then
          export QT_IM_MODULE=${lib.escapeShellArg qtModule}
          export QT_IM_MODULES=${lib.escapeShellArg qtModule}
        fi
      ''}

      # dbus-daemon has no unset operation. Clear old values there and
      # remove them from systemd's environment before starting the desktop.
      update=(NIXOS_INPUT_METHOD)
      clear=()
      for key in ${lib.concatStringsSep " " managedVariables}; do
        if [[ -v $key ]]; then
          update+=("$key")
        else
          update+=("$key=")
          clear+=("$key")
        fi
      done
      ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd "''${update[@]}"
      if (( ''${#clear[@]} )); then
        ${config.systemd.package}/bin/systemctl --user unset-environment "''${clear[@]}"
      fi

      ${framework.sessionCommands or ""}
      exec "$@"
    '';
}
