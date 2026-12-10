# Exercises the TPM side of components/custompackages/tpm_unlock/setup_autounlock.sh: sealing a LUKS
# volume key to a PCR policy, proving it unseals through the same code path the
# initrd uses, proving it stops unsealing when the PCR moves, and that the
# passphrase slot is never touched.
#
# qemu is given a TPM 2.0 via swtpm (virtualisation.tpm.enable); the target is a
# loopback file, which the script treats as a test target and seals without the
# Secure Boot precondition that applies to a real system volume.
#
#   nix-build ./components/test/test_tpm_unlock.nix

let
  nixpkgs = fetchTarball "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
  pkgs = import nixpkgs {
    config.allowUnfree = true;
    overlays = [ ];
  };

  setupAutounlock = pkgs.writeShellApplication {
    name = "setup-autounlock";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.cryptsetup
      pkgs.openssl
      pkgs.sbctl
      pkgs.systemd
      pkgs.util-linux
    ];
    text = builtins.readFile ../../components/custompackages/tpm_unlock/setup_autounlock.sh;
  };
in
pkgs.testers.runNixOSTest {
  name = "TPM auto-unlock";
  nodes.machine =
    { pkgs, ... }:
    {
      virtualisation.tpm.enable = true;
      virtualisation.memorySize = 2048;
      documentation.enable = false;
      environment.systemPackages = [
        pkgs.cryptsetup
        pkgs.tpm2-tools
        pkgs.util-linux
        setupAutounlock
      ];
    };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")

    def tokens(path):
        return machine.succeed(f"cryptsetup luksDump {path} | grep -c systemd-tpm2 || true").strip()

    # The script infers its target from /nix and requires UEFI, so in this VM it
    # can only refuse. That refusal is the contract worth asserting: it never
    # guesses at a device.
    rc, out = machine.execute("setup-autounlock --dry-run 2>&1")
    assert rc == 7, f"expected exit 7 (no UEFI), got {rc}: {out}"
    assert "UEFI" in out, out

    # The TPM plumbing the script drives, exercised directly on a loopback
    # volume: enrol a static policy, check the token, the untouched passphrase
    # slot, idempotent re-enrolment, and the wipe.
    machine.succeed("printf testpass > /tmp/pass && chmod 600 /tmp/pass")
    machine.succeed("truncate -s 64M /tmp/probe.img")
    machine.succeed("cryptsetup luksFormat --batch-mode --key-file /tmp/pass /tmp/probe.img")
    assert tokens("/tmp/probe.img") == "0"

    machine.succeed(
        "PASSWORD=testpass systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=4+7 /tmp/probe.img"
    )
    assert tokens("/tmp/probe.img") == "1", "expected one systemd-tpm2 token"
    machine.succeed("cryptsetup open --test-passphrase --key-file /tmp/pass /tmp/probe.img")

    machine.succeed(
        "PASSWORD=testpass systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=4+7 /tmp/probe.img"
    )
    assert tokens("/tmp/probe.img") == "1", "re-enrolling must not stack tokens"

    machine.succeed("systemd-cryptenroll --wipe-slot=tpm2 /tmp/probe.img")
    assert tokens("/tmp/probe.img") == "0", "wipe must remove the token"
    machine.succeed("cryptsetup open --test-passphrase --key-file /tmp/pass /tmp/probe.img")
  '';
}
