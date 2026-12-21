{ pkgs, ... }:
let
  setSession = pkgs.callPackage ../modules/services/x11/display-managers/account-service-util.nix { };
in
{
  name = "input-method-sessions";

  nodes.machine =
    { lib, ... }:
    {
      imports = [ ./common/user-account.nix ];

      # Keep the activation environment alive across logouts.
      users.users.alice.linger = true;
      services.desktopManager.gnome.enable = true;
      services.gnome.core-apps.enable = false;
      programs.niri.enable = true;
      services.displayManager = {
        gdm.enable = true;
        autoLogin.user = "alice";
        defaultSession = lib.mkForce null;
        generic.preStart = ''
          session=gnome
          if test -e /run/test-session; then
            read -r session < /run/test-session
          fi
          ${setSession}/bin/set-session "$session"
        '';
      };

      i18n.inputMethod = {
        # GNOME provides the default.
        bySession.niri = "fcitx5";
        ibus.engines = [ pkgs.ibus-engines.rime ];
        fcitx5 = {
          waylandFrontend = true;
          addons = [ pkgs.fcitx5-rime ];
          settings.inputMethod = {
            GroupOrder."0" = "Default";
            "Groups/0" = {
              Name = "Default";
              "Default Layout" = "us";
              DefaultIM = "rime";
            };
            "Groups/0/Items/0".Name = "keyboard-us";
            "Groups/0/Items/1".Name = "rime";
          };
        };
      };

      virtualisation.memorySize = 3072;
      virtualisation.qemu.options = [ "-vga none -device virtio-gpu-pci" ];
    };

  testScript = /* python */ ''
    from datetime import timedelta

    user = "systemctl --user --machine=alice@"
    run = "runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/1000 systemd-run --user --quiet --wait --pipe"

    def running(daemon: str) -> str:
        # The process name may be truncated to e.g. .ibus-daemon-wr.
        return f"pgrep -u alice -f '^([^ ]*/)?[.]?{daemon}(-wrapped_*)?( |$)'"

    def switch_to(session: str) -> None:
        if session == "gnome":
            # niri runs in a user service and can outlive GDM.
            machine.succeed(f"{user} start niri-shutdown.target")
        machine.succeed("systemctl stop display-manager")
        machine.wait_until_succeeds(
            f"test $({user} show graphical-session.target -p ActiveState --value) = inactive",
            timeout=timedelta(seconds=30),
        )
        machine.succeed(f"echo {session} > /run/test-session")
        machine.succeed("systemctl start display-manager")

    def check_session(desktop: str, method: str, daemon: str, other: str) -> None:
        machine.wait_for_unit("display-manager.service")
        machine.wait_until_succeeds(running(daemon), timeout=timedelta(seconds=90))
        machine.wait_for_unit("graphical-session.target", "alice")
        machine.fail(running(other))
        env = machine.succeed(f"{user} show-environment").splitlines()
        assert f"XDG_CURRENT_DESKTOP={desktop}" in env, env
        assert f"NIXOS_INPUT_METHOD={method}" in env, env
        assert not any(line.startswith("GTK_IM_MODULE=") for line in env), env
        if method == "ibus":
            assert "XMODIFIERS=@im=ibus" in env
            assert "QT_IM_MODULE=ibus" in env
            machine.succeed(f"{run} ibus list-engine | grep rime")
        else:
            assert "XMODIFIERS=@im=fcitx" in env
            assert not any(line.startswith(("QT_IM_MODULE=", "QT_IM_MODULES=")) for line in env), env
            # There is no focused text field yet, so query the configured group.
            machine.wait_until_succeeds(
                f"{run} busctl --user call org.fcitx.Fcitx5 /controller "
                "org.fcitx.Fcitx.Controller1 InputMethodGroupInfo s Default | grep rime",
                timeout=timedelta(seconds=45),
            )

    with subtest("Both GTK modules are available"):
        machine.wait_for_unit("multi-user.target")
        for im in ("ibus", "fcitx"):
            machine.succeed(f"grep '^\"{im}\" ' /run/current-system/sw/etc/gtk-3.0/immodules.cache")

    with subtest("GNOME starts IBus"):
        check_session("GNOME", "ibus", "ibus-daemon", "fcitx5")

    with subtest("niri starts Fcitx5"):
        switch_to("niri")
        check_session("niri", "fcitx5", "fcitx5", "ibus-daemon")

    with subtest("Return to GNOME"):
        switch_to("gnome")
        check_session("GNOME", "ibus", "ibus-daemon", "fcitx5")
  '';
}
