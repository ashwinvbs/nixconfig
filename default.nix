{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./components
    ./hosts
  ];
}
