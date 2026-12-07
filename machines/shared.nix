{
  lib,
  machine,
  ...
}:
{
  # Set hostname based on output name
  networking.hostName = lib.mkDefault machine;
}
