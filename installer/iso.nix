{ pkgs, gatewaySystem, diskoPackage, ... }:
{
  isoImage.forceTextMode = true;
  isoImage.storeContents = [ gatewaySystem diskoPackage ];
  environment.etc."gw0-system".text = "${gatewaySystem}\n";
  environment.systemPackages = [ diskoPackage pkgs.git ];
  boot.kernelParams = [ "nomodeset" "systemd.unit=multi-user.target" ];
}
