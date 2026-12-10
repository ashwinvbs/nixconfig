{ ... }:

{
  imports = [
    ./base.nix
    ./users.nix
    ./workstation.nix

    ./customcommands
    ./custompackages
    ./hardware
    ./packageconfig
  ];
}
