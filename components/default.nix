{ ... }:

{
  imports = [
    ./base.nix
    ./users.nix
    ./workstation.nix

    ./custompackages
    ./hardware
    ./packageconfig
  ];
}
