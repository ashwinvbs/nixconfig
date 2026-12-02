{ ... }:

{
  imports = [
    ./base.nix
    ./users.nix
    ./workstation.nix

    ./customcommands
    ./hardware
    ./packageconfig
  ];
}
